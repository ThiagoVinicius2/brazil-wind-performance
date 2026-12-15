"""Download ONS Parquet files and load them into DuckDB (schema `raw`).

Idempotency rules:
- A monthly file replaces all rows of its month (delete + insert in one transaction).
- A snapshot file replaces the whole table.
- A file whose ETag matches the last successful load is skipped (no download, no write).
Running the same command twice therefore leaves the same row counts.
"""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from pathlib import Path

import duckdb
import requests

from ingest.sources import Dataset, RemoteFile

log = logging.getLogger(__name__)

LOG_TABLE = "raw._ingest_log"


def connect(db_path: Path) -> duckdb.DuckDBPyConnection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect(str(db_path))
    con.execute("create schema if not exists raw")
    con.execute(
        f"""
        create table if not exists {LOG_TABLE} (
            dataset     varchar not null,
            source_key  varchar not null,
            month       varchar,
            etag        varchar not null,
            size_bytes  bigint,
            row_count   bigint,
            loaded_at   timestamptz not null,
            primary key (dataset, source_key)
        )
        """
    )
    return con


def download(remote: RemoteFile, dest_dir: Path, session: requests.Session) -> Path:
    """Download to dest_dir, writing to a temp file first so a crash never leaves a partial file."""
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest = dest_dir / remote.filename
    marker = dest.with_suffix(dest.suffix + ".etag")
    if dest.exists() and marker.exists() and marker.read_text() == remote.etag:
        return dest
    tmp = dest.with_suffix(dest.suffix + ".part")
    with session.get(remote.url, stream=True, timeout=300) as resp:
        resp.raise_for_status()
        with tmp.open("wb") as fh:
            for chunk in resp.iter_content(chunk_size=1 << 20):
                fh.write(chunk)
    if tmp.stat().st_size != remote.size:
        tmp.unlink()
        raise IOError(f"size mismatch for {remote.key}: expected {remote.size}")
    tmp.replace(dest)
    marker.write_text(remote.etag)
    return dest


def already_loaded(con: duckdb.DuckDBPyConnection, dataset: Dataset, remote: RemoteFile) -> bool:
    rows = con.execute(
        f"select etag from {LOG_TABLE} where dataset = ? and source_key = ?",
        [dataset.table, remote.key],
    ).fetchall()
    return bool(rows) and rows[0][0] == remote.etag


def _table_exists(con: duckdb.DuckDBPyConnection, table: str) -> bool:
    return bool(
        con.execute(
            "select 1 from information_schema.tables where table_schema = 'raw' and table_name = ?",
            [table],
        ).fetchall()
    )


def _add_new_columns(con: duckdb.DuckDBPyConnection, table: str, parquet: str) -> None:
    """Schema evolution: if ONS adds a column, add it to the raw table instead of failing."""
    existing = {
        r[0]
        for r in con.execute(
            "select column_name from information_schema.columns where table_schema = 'raw' and table_name = ?",
            [table],
        ).fetchall()
    }
    for name, dtype, *_ in con.execute("describe select * from read_parquet(?)", [parquet]).fetchall():
        if name not in existing:
            log.warning("raw.%s: new column %s %s", table, name, dtype)
            con.execute(f'alter table raw.{table} add column "{name}" {dtype}')


def load_file(con: duckdb.DuckDBPyConnection, dataset: Dataset, remote: RemoteFile, local: Path) -> int:
    table = f"raw.{dataset.table}"
    parquet = str(local)
    loaded_at = datetime.now(timezone.utc)
    meta = "? as _source_file, ?::varchar as _source_month, ?::timestamptz as _loaded_at"
    params = [remote.filename, remote.month, loaded_at, parquet]

    con.execute("begin transaction")
    try:
        if not _table_exists(con, dataset.table):
            con.execute(f"create table {table} as select *, {meta} from read_parquet(?) limit 0", params)
        else:
            _add_new_columns(con, dataset.table, parquet)

        if dataset.monthly:
            con.execute(f"delete from {table} where _source_month = ?", [remote.month])
        else:
            con.execute(f"delete from {table}")

        con.execute(f"insert into {table} by name select *, {meta} from read_parquet(?)", params)
        row_count = con.execute("select count(*) from read_parquet(?)", [parquet]).fetchall()[0][0]

        con.execute(
            f"""
            insert or replace into {LOG_TABLE}
            (dataset, source_key, month, etag, size_bytes, row_count, loaded_at)
            values (?, ?, ?, ?, ?, ?, ?)
            """,
            [dataset.table, remote.key, remote.month, remote.etag, remote.size, row_count, loaded_at],
        )
        con.execute("commit")
    except Exception:
        con.execute("rollback")
        raise
    return row_count
