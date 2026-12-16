-- Aggregating to months must not lose or invent energy.
-- Compares each month's waterfall totals in fct_plant_month_losses with fct_plant_halfhour.
-- Fails for any month where a total differs by more than 1 MWh.

with halfhour as (
    select
        source_month as year_month,
        sum(possible_energy_mwh)  as possible_mwh,
        sum(actual_energy_mwh)    as actual_mwh,
        sum(curtailment_loss_mwh) as curtailment_mwh,
        sum(performance_loss_mwh) as performance_mwh
    from {{ ref('fct_plant_halfhour') }}
    group by 1
),

monthly as (
    select
        year_month,
        sum(possible_energy_mwh)  as possible_mwh,
        sum(actual_energy_mwh)    as actual_mwh,
        sum(curtailment_loss_mwh) as curtailment_mwh,
        sum(performance_loss_mwh) as performance_mwh
    from {{ ref('fct_plant_month_losses') }}
    group by 1
)

select coalesce(h.year_month, m.year_month) as year_month, h.*, m.*
from halfhour h
full outer join monthly m on h.year_month = m.year_month
where h.year_month is null
   or m.year_month is null
   or abs(h.possible_mwh - m.possible_mwh) > 1
   or abs(h.actual_mwh - m.actual_mwh) > 1
   or abs(h.curtailment_mwh - m.curtailment_mwh) > 1
   or abs(h.performance_mwh - m.performance_mwh) > 1
