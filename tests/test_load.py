"""Offline tests for the loader: no network, tiny Parquet files written on the fly."""

from pathlib import Path

import duckdb

from ingest.load import already_loaded, connect, load_file
from ingest.sources import DATASETS, RemoteFile

DETAIL = DATASETS["wind_plant_halfhour"]
CAPACITY = DATASETS["generation_capacity"]


def _parquet(path: Path, sql: str) -> Path:
    duckdb.sql(f"copy ({sql}) to '{path}' (format parquet)")
    return path


def _remote(name: str, month: str | None, etag: str) -> RemoteFile:
    return RemoteFile(key=f"dataset/x/{name}", etag=etag, size=0, month=month)


def _count(con, month=None):
    if month is None:
        return con.execute("select count(*) from raw.wind_plant_halfhour").fetchall()[0][0]
    return con.execute(
        "select count(*) from raw.wind_plant_halfhour where _source_month = ?", [month]
    ).fetchall()[0][0]


def test_loading_same_month_twice_does_not_duplicate(tmp_path):
    con = connect(tmp_path / "w.duckdb")
    f = _parquet(tmp_path / "a.parquet", "select 'P' || i as ceg, i::double as val from range(10) t(i)")
    remote = _remote("D_2026_11.parquet", "2026-11", "e1")
    load_file(con, DETAIL, remote, f)
    load_file(con, DETAIL, remote, f)
    assert _count(con) == 10
    assert already_loaded(con, DETAIL, remote)
    assert not already_loaded(con, DETAIL, _remote("D_2026_11.parquet", "2026-11", "e2"))


def test_reload_replaces_only_its_month(tmp_path):
    con = connect(tmp_path / "w.duckdb")
    nov = _parquet(tmp_path / "nov.parquet", "select 'P' || i as ceg, 1.0 as val from range(10) t(i)")
    dec = _parquet(tmp_path / "dec.parquet", "select 'P' || i as ceg, 1.0 as val from range(4) t(i)")
    dec2 = _parquet(tmp_path / "dec2.parquet", "select 'P' || i as ceg, 1.0 as val from range(6) t(i)")
    load_file(con, DETAIL, _remote("D_2026_11.parquet", "2026-11", "a"), nov)
    load_file(con, DETAIL, _remote("D_2026_12.parquet", "2026-12", "b"), dec)
    load_file(con, DETAIL, _remote("D_2026_12.parquet", "2026-12", "c"), dec2)  # month grew
    assert _count(con, "2026-11") == 10
    assert _count(con, "2026-12") == 6


def test_new_column_is_added_not_fatal(tmp_path):
    con = connect(tmp_path / "w.duckdb")
    old = _parquet(tmp_path / "old.parquet", "select 'P1' as ceg, 1.0 as val")
    new = _parquet(tmp_path / "new.parquet", "select 'P1' as ceg, 1.0 as val, 7 as extra")
    load_file(con, DETAIL, _remote("D_2026_10.parquet", "2026-10", "a"), old)
    load_file(con, DETAIL, _remote("D_2026_11.parquet", "2026-11", "b"), new)
    rows = con.execute("select _source_month, extra from raw.wind_plant_halfhour order by 1").fetchall()
    assert rows == [("2026-10", None), ("2026-11", 7)]


def test_snapshot_replaces_whole_table(tmp_path):
    con = connect(tmp_path / "w.duckdb")
    a = _parquet(tmp_path / "a.parquet", "select 'U' || i as ceg from range(5) t(i)")
    b = _parquet(tmp_path / "b.parquet", "select 'U' || i as ceg from range(3) t(i)")
    load_file(con, CAPACITY, _remote("CAPACIDADE_GERACAO.parquet", None, "a"), a)
    load_file(con, CAPACITY, _remote("CAPACIDADE_GERACAO.parquet", None, "b"), b)
    assert con.execute("select count(*) from raw.generation_capacity").fetchall()[0][0] == 3
