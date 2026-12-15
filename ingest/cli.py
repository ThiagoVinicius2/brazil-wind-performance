"""Command line entry point.

    python -m ingest                      # 2025-01 up to the latest month available
    python -m ingest --start 2026-11 --end 2026-11
    python -m ingest --summary            # only print row counts per month
"""

from __future__ import annotations

import argparse
import logging
import re
from pathlib import Path

import requests

from ingest.load import already_loaded, connect, download, load_file
from ingest.sources import DATASETS, list_files

DEFAULT_DB = Path("data/warehouse.duckdb")
DEFAULT_RAW_DIR = Path("data/raw")
DEFAULT_START = "2025-01"

log = logging.getLogger("ingest")


def _month(value: str) -> str:
    if not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", value):
        raise argparse.ArgumentTypeError("use YYYY-MM")
    return value


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    p = argparse.ArgumentParser(prog="python -m ingest", description="Load ONS wind data into DuckDB.")
    p.add_argument("--start", type=_month, default=DEFAULT_START, help="first month, YYYY-MM (default 2025-01)")
    p.add_argument("--end", type=_month, default=None, help="last month, YYYY-MM (default: latest available)")
    p.add_argument("--db", type=Path, default=DEFAULT_DB, help="DuckDB file (default data/warehouse.duckdb)")
    p.add_argument("--raw-dir", type=Path, default=DEFAULT_RAW_DIR, help="where Parquet files are cached")
    p.add_argument(
        "--dataset", choices=sorted(DATASETS), action="append", help="limit to these datasets (repeatable)"
    )
    p.add_argument("--force", action="store_true", help="reload even if the file ETag did not change")
    p.add_argument("--summary", action="store_true", help="only print row counts per month and exit")
    return p.parse_args(argv)


def print_summary(con) -> None:
    print("\nRows per month in raw:")
    print(f"{'month':<9} {'wind_plant_halfhour':>20} {'wind_complex_halfhour':>22}")
    rows = con.execute(
        """
        with p as (select _source_month m, count(*) n from raw.wind_plant_halfhour group by 1),
             c as (select _source_month m, count(*) n from raw.wind_complex_halfhour group by 1)
        select coalesce(p.m, c.m) m, p.n, c.n from p full join c on p.m = c.m order by 1
        """
    ).fetchall()
    for m, p, c in rows:
        print(f"{m:<9} {p or 0:>20,} {c or 0:>22,}")
    cap = con.execute("select count(*) from raw.generation_capacity").fetchall()[0][0]
    print(f"\nraw.generation_capacity (snapshot): {cap:,} generating units")


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    con = connect(args.db)

    if not args.summary:
        session = requests.Session()
        for key in args.dataset or list(DATASETS):
            dataset = DATASETS[key]
            remote_files = list_files(dataset, session)
            if dataset.monthly:
                remote_files = [
                    f for f in remote_files if f.month >= args.start and (args.end is None or f.month <= args.end)
                ]
            if not remote_files:
                log.warning("%s: no files in range", dataset.table)
            for remote in remote_files:
                label = f"{dataset.table} {remote.month or 'snapshot'}"
                if not args.force and already_loaded(con, dataset, remote):
                    log.info("%s: unchanged, skipped", label)
                    continue
                local = download(remote, args.raw_dir / dataset.name, session)
                rows = load_file(con, dataset, remote, local)
                log.info("%s: loaded %s rows", label, f"{rows:,}")

    print_summary(con)
    con.close()
    return 0
