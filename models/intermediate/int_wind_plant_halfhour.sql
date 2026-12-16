-- One wind plant, one 30-minute interval, with everything the marts need in one place:
--   * the plant's own readings (wind, estimated and actual generation, curtailment flag)
--   * from its complex at the same instant: the curtailment reason and available capacity
--   * the plant's installed capacity on that day
-- Joins only, no business rules: the loss calculations live in fct_plant_halfhour.

with plant as (

    select * from {{ ref('stg_ons__wind_plant_halfhour') }}

),

complex as (

    select
        complex_ons_id,
        interval_start_at,
        available_capacity_mw       as complex_available_capacity_mw,
        actual_generation_mw        as complex_actual_generation_mw,
        curtailment_reason_code,
        curtailment_origin_code,
        curtailed_minutes
    from {{ ref('stg_ons__wind_complex_halfhour') }}

),

capacity as (

    select * from {{ ref('int_wind_plant_capacity_daily') }}

),

joined as (

    select
        plant.plant_ceg,
        plant.interval_start_at,
        plant.interval_start_at::date                   as interval_date,
        plant.source_month,

        plant.plant_name,
        plant.complex_ons_id,
        plant.complex_name,
        plant.is_standalone_plant,
        plant.subsystem_code,
        plant.state_code,

        plant.wind_speed_ms,
        plant.is_wind_invalid,
        plant.is_wind_invalid or plant.is_wind_scada_invalid as is_wind_data_suspect,
        plant.estimated_generation_mw,
        plant.estimate_method,
        plant.actual_generation_mw,
        plant.is_curtailed,

        complex.curtailment_reason_code,
        complex.curtailment_origin_code,
        complex.curtailed_minutes,
        complex.complex_available_capacity_mw,
        complex.complex_actual_generation_mw,

        capacity.installed_capacity_mw

    from plant
    -- Complex grain is (complex, instant), so this join can neither drop nor duplicate plant rows.
    -- A test checks that the row count stays equal to staging.
    left join complex
        on plant.complex_ons_id = complex.complex_ons_id
       and plant.interval_start_at = complex.interval_start_at
    left join capacity
        on plant.plant_ceg = capacity.plant_ceg
       and plant.interval_start_at::date = capacity.capacity_date

)

select * from joined
