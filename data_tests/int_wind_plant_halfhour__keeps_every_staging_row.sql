-- A join that drops or duplicates rows silently changes every energy total downstream.
-- Fails (returns a row) when the intermediate model and staging have different row counts.

with counts as (
    select
        (select count(*) from {{ ref('stg_ons__wind_plant_halfhour') }}) as staging_rows,
        (select count(*) from {{ ref('int_wind_plant_halfhour') }})     as intermediate_rows
)

select *
from counts
where staging_rows <> intermediate_rows
