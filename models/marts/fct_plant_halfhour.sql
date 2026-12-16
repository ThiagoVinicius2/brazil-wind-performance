-- One wind plant, one 30-minute interval, with its energy split into a loss waterfall:
--
--   possible = actual + curtailment loss + performance loss      (holds on every row)
--
-- Rules (see README, "Method"):
--   * possible     = ONS wind-based estimate, only when it is reliable: built from the plant's
--                    power curve with a valid wind reading (~90% of rows). Otherwise (wind reading
--                    invalid, no curve, or ONS fell back to past periods / physical guarantee)
--                    possible = actual, so the row adds no loss instead of an invented one.
--   * curtailment  = possible - actual, only in curtailed intervals, never below zero.
--   * performance  = whatever is left: possible - actual - curtailment. Negative when the plant
--                    produced more than the estimate (the estimate is a model and can be low).
-- Energy (MWh) = average power over the interval (MW) * 0.5 h.

with halfhour as (

    select * from {{ ref('int_wind_plant_halfhour') }}

),

energy as (

    select
        *,
        {{ has_reliable_estimate() }}                               as has_reliable_estimate,
        case
            when {{ has_reliable_estimate() }} then estimated_generation_mw
            else actual_generation_mw
        end * 0.5                                                   as possible_energy_mwh,
        actual_generation_mw * 0.5                                  as actual_energy_mwh
    from halfhour

),

losses as (

    select
        *,
        case
            when is_curtailed then greatest(possible_energy_mwh - actual_energy_mwh, 0)
            else 0
        end as curtailment_loss_mwh
    from energy

),

final as (

    select
        -- keys
        plant_ceg,
        interval_start_at,
        interval_date,
        source_month,

        -- where
        complex_ons_id,
        subsystem_code,
        state_code,

        -- readings
        wind_speed_ms,
        is_wind_data_suspect,
        estimated_generation_mw,
        estimate_method,
        has_reliable_estimate,
        actual_generation_mw,
        installed_capacity_mw,
        complex_available_capacity_mw,
        actual_generation_mw > installed_capacity_mw * 1.1          as is_generation_above_capacity,

        -- curtailment
        is_curtailed,
        curtailment_reason_code,
        curtailment_origin_code,

        -- energy waterfall (MWh)
        possible_energy_mwh,
        actual_energy_mwh,
        curtailment_loss_mwh,
        possible_energy_mwh - actual_energy_mwh - curtailment_loss_mwh as performance_loss_mwh

    from losses

)

select * from final
