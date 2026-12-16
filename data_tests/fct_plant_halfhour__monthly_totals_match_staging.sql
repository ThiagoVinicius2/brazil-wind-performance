-- The fact table must carry exactly the energy that came from ONS, month by month.
-- Compares monthly possible and actual energy in fct_plant_halfhour with the same totals
-- computed straight from staging. Fails for any month that differs by more than 1 MWh.

with staging as (
    select
        source_month,
        sum(case when {{ has_reliable_estimate() }} then estimated_generation_mw
                 else actual_generation_mw end) * 0.5                     as possible_mwh,
        sum(actual_generation_mw) * 0.5                                    as actual_mwh
    from {{ ref('stg_ons__wind_plant_halfhour') }}
    group by 1
),

fact as (
    select
        source_month,
        sum(possible_energy_mwh) as possible_mwh,
        sum(actual_energy_mwh)   as actual_mwh
    from {{ ref('fct_plant_halfhour') }}
    group by 1
)

select
    coalesce(staging.source_month, fact.source_month) as source_month,
    staging.possible_mwh as staging_possible_mwh,
    fact.possible_mwh    as fact_possible_mwh,
    staging.actual_mwh   as staging_actual_mwh,
    fact.actual_mwh      as fact_actual_mwh
from staging
full outer join fact on staging.source_month = fact.source_month
where staging.source_month is null
   or fact.source_month is null
   or abs(staging.possible_mwh - fact.possible_mwh) > 1
   or abs(staging.actual_mwh - fact.actual_mwh) > 1
