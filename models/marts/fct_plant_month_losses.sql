-- One wind plant, one month: the loss waterfall and the wind-farm OEE ratios.
--
--   possible = actual + curtailment loss (ENE + REL + CNF) + performance loss
--
--   availability    = average complex availability in the month (null when not trusted)
--   performance     = actual / possible, only in intervals NOT curtailed and with a reliable estimate
--   grid acceptance = 1 - curtailment loss / possible
--   wind OEE        = availability * performance * grid acceptance
--
-- Availability is reported next to the energy waterfall, not inside it: ONS gives it per complex
-- and in MW, while the waterfall is per plant and in MWh.

with halfhour as (

    select
        fct.*,
        avail.availability_ratio
    from {{ ref('fct_plant_halfhour') }} as fct
    left join {{ ref('int_wind_complex_availability_halfhour') }} as avail
        on fct.complex_ons_id = avail.complex_ons_id
       and fct.interval_start_at = avail.interval_start_at

),

monthly as (

    select
        plant_ceg,
        source_month                                                    as year_month,
        min(interval_date)                                              as first_interval_date,
        count(*)                                                        as intervals,
        count(*) filter (where is_curtailed)                            as curtailed_intervals,
        avg(installed_capacity_mw)                                      as avg_installed_capacity_mw,

        -- energy waterfall (MWh)
        sum(possible_energy_mwh)                                        as possible_energy_mwh,
        sum(actual_energy_mwh)                                          as actual_energy_mwh,
        sum(curtailment_loss_mwh)                                       as curtailment_loss_mwh,
        coalesce(sum(curtailment_loss_mwh) filter (where curtailment_reason_code = 'ENE'), 0) as curtailment_loss_ene_mwh,
        coalesce(sum(curtailment_loss_mwh) filter (where curtailment_reason_code = 'REL'), 0) as curtailment_loss_rel_mwh,
        coalesce(sum(curtailment_loss_mwh) filter (where curtailment_reason_code = 'CNF'), 0) as curtailment_loss_cnf_mwh,
        sum(performance_loss_mwh)                                       as performance_loss_mwh,

        -- inputs for the ratios
        -- performance is measured only where it can be: not curtailed, reliable estimate
        coalesce(sum(possible_energy_mwh) filter (where not is_curtailed and has_reliable_estimate), 0) as possible_energy_performance_base_mwh,
        coalesce(sum(actual_energy_mwh)   filter (where not is_curtailed and has_reliable_estimate), 0) as actual_energy_performance_base_mwh,
        sum(installed_capacity_mw * 0.5)                                as installed_energy_mwh,
        avg(has_reliable_estimate::int)                                 as reliable_estimate_share,
        avg(availability_ratio)                                         as availability,
        avg((availability_ratio is not null)::int)                      as availability_coverage

    from halfhour
    group by plant_ceg, source_month

),

ratios as (

    select
        *,
        actual_energy_performance_base_mwh / nullif(possible_energy_performance_base_mwh, 0) as performance_ratio,
        1 - curtailment_loss_mwh / nullif(possible_energy_mwh, 0)                 as grid_acceptance,
        actual_energy_mwh / nullif(installed_energy_mwh, 0)                       as capacity_factor
    from monthly

)

select
    *,
    availability * performance_ratio * grid_acceptance as wind_oee
from ratios
