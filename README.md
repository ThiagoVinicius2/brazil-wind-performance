# Brazil Wind Performance

Analytics engineering project on **real operational data from Brazil's grid operator (ONS)**:
how much energy Brazilian wind farms could have produced from the wind, how much they actually
delivered, and where the gap went (plant performance vs. grid curtailment by reason).

Stack: Python ingestion → DuckDB → dbt (dbt-duckdb) → dashboard. *Work in progress.*

## Status

| Week | Deliverable | Status |
|---|---|---|
| 1 | Idempotent ingestion, 2025-01 → latest month | ✅ done |
| 2 | dbt staging + tests | ✅ done |
| 3 | Marts and loss waterfall (reconciliation test) | 🚧 in progress |
| 4 | CI + dbt docs | ⏳ |
| 5 | Public dashboard + method/limits write-up | ⏳ |
| 6 | Scheduled monthly refresh | ⏳ |

## Data source

ONS open data ([dados.ons.org.br](https://dados.ons.org.br)), served from the public bucket
`https://ons-aws-prod-opendata.s3.amazonaws.com/dataset/<name>/`. No login, no key.

| Raw table | ONS dataset | Grain | Contents |
|---|---|---|---|
| `raw.wind_plant_halfhour` | `restricao_coff_eolica_detail_tm` | plant × 30 min | measured wind, wind-based estimated generation, actual generation, curtailment flag |
| `raw.wind_complex_halfhour` | `restricao_coff_eolica_tm` | complex × 30 min | availability (MW), curtailment reason (ENE / REL / CNF), unrealized energy |
| `raw.generation_capacity` | `capacidade-geracao` | generating unit (snapshot) | installed capacity (MW), commissioning / decommissioning dates, CEG |

Why wind and not hydro/thermal: hydro and thermal plants generate what ONS dispatches, so low
output is not a performance loss. Wind has a physical "possible output" (from wind speed) to
compare against, which makes an OEE-style breakdown honest.

## Running the ingestion

```bash
python -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
python -m ingest                 # 2025-01 up to the latest month (~450 MB of Parquet)
python -m ingest --summary       # row counts per month
```

Options: `--start/--end YYYY-MM`, `--dataset <name>`, `--force`, `--db`, `--raw-dir`.

How it stays idempotent:
- each monthly file **replaces its own month** (delete + insert in one transaction);
- the capacity snapshot replaces the whole table;
- files whose S3 ETag has not changed since the last load are skipped (tracked in `raw._ingest_log`),
  so the current, still-growing month is reloaded only when ONS republishes it;
- new columns added by ONS are added to the raw table instead of breaking the load.

Every raw row carries `_source_file`, `_source_month` and `_loaded_at`.

```bash
pytest -q                        # offline loader tests (no network)
```

## dbt: staging layer

```bash
dbt build                        # builds the staging views and runs every test
dbt source freshness             # is the ONS data recent enough?
```

`models/staging/ons/` has one view per raw table (`stg_ons__*`): English column names,
trimmed text, typed dates, and ONS codes translated (e.g. `Supervisão` → `scada`).
Staging keeps the source grain, so there are no joins or business rules here.
Staging models are views, except `stg_ons__wind_plant_halfhour` (~36M rows), which is a table
so its deduplication runs once instead of in every test.

Memory: `profiles.yml` caps DuckDB at 3 GB (it spills to disk beyond that), so the full build
runs on a default 8 GB GitHub Codespace. Peak use is about 3.3 GB. Change it with
`DUCKDB_MEMORY_LIMIT=6GB dbt build`.

Data issues found and how they are handled:

| Issue in the ONS data | Handling |
|---|---|
| 145 duplicated plant rows (April 2025, 2 plants) | deduplicated in staging, keeping the row that has an estimate |
| 11 standalone plants have no complex code | their own plant code is used (ONS lists them that way in the complex dataset); flagged `is_standalone_plant` |
| 39 complex intervals report 31 curtailed minutes in a 30-minute slot | test **warns** |
| 9 wind readings above 50 m/s not flagged invalid by ONS | test **warns** |
| 8 thermal/solar units decommissioned before entering operation | test **warns** (no wind units affected) |

Warnings are kept on purpose: they keep known quirks visible without blocking the build,
and they show up if the count grows. No test is disabled.

## dbt: intermediate and marts (in progress)

```
staging (clean, 1:1 with ONS)  →  intermediate (joins)  →  marts (answers)
```

| Model | Grain | What it does |
|---|---|---|
| `int_wind_plant_capacity_daily` | plant × day | installed MW from the units in commercial operation that day |
| `int_wind_plant_halfhour` | plant × 30 min | plant readings + its complex at that instant (curtailment reason, availability) + capacity |
| `fct_plant_halfhour` | plant × 30 min | the energy loss waterfall (below) |
| `dim_plant` | plant | name, complex, state, capacity, `has_suspect_capacity` |
| `dim_date` | day | calendar: year, month, weekday, month-end |
| `fct_plant_month_losses` | plant × month | waterfall and OEE ratios per month (next) |

### Method: the loss waterfall

Every plant half-hour satisfies `possible = actual + curtailment loss + performance loss` (MWh):

- **possible**: ONS wind-based estimate (a power-curve model, not a measurement). When ONS has
  no estimate (~0.05% of rows, plants without a power curve), possible = actual, so no loss.
- **curtailment loss**: possible − actual, only in intervals ONS curtailed, never below zero.
  Split by reason: ENE (energy surplus), REL (grid reliability), CNF (external unavailability).
- **performance loss**: the remainder. Negative when the plant beat the estimate, which happens
  because the estimate can be low; reported as is, not hidden.

November 2026: possible 10.98 TWh = actual 8.51 + curtailment 2.05 (ENE 80%, REL 18%, CNF 2%)
+ performance 0.42.

Tests that protect the totals: the intermediate join keeps exactly the staging row count; the
waterfall adds up on every row; monthly possible and actual energy in the fact table equal
staging; every plant and date in the fact table exists in `dim_plant` and `dim_date`.

### Known limits

- **Capacity**: 14 plants regularly exceed 110% of their listed capacity (e.g. Casqueira II,
  listed 11.8 MW, produces ~46 MW): the ONS capacity table misses some of their units. They are
  flagged `has_suspect_capacity`. The waterfall does not use capacity, so it is unaffected.
- **Spikes**: 0.18% of half-hours show generation above 110% of capacity (flagged
  `is_generation_above_capacity`, warn test).
- **Availability** exists only per complex in ONS data, not per plant.
