-- One row per wind plant that appears in the ONS half-hourly data.
-- Descriptive attributes come from the plant's most recent interval (names and complexes
-- change over time); capacity and dates come from the ONS capacity table.

with halfhour as (

    select * from {{ ref('stg_ons__wind_plant_halfhour') }}

),

latest as (

    select
        plant_ceg,
        arg_max(plant_ons_id, interval_start_at)        as plant_ons_id,
        arg_max(plant_name, interval_start_at)          as plant_name,
        arg_max(complex_ons_id, interval_start_at)      as complex_ons_id,
        arg_max(complex_name, interval_start_at)        as complex_name,
        arg_max(is_standalone_plant, interval_start_at) as is_standalone_plant,
        arg_max(subsystem_code, interval_start_at)      as subsystem_code,
        arg_max(state_code, interval_start_at)          as state_code,
        arg_max(operation_mode, interval_start_at)      as operation_mode,
        min(interval_start_at)::date                    as first_data_date,
        max(interval_start_at)::date                    as last_data_date
    from halfhour
    group by plant_ceg

),

units as (

    select
        plant_ceg,
        sum(effective_capacity_mw)          as installed_capacity_mw,
        count(*)                            as generating_units,
        min(commercial_operation_date)      as first_operation_date,
        max(commercial_operation_date)      as last_operation_date,
        mode(owner_agent)                   as owner_agent,
        mode(operator_agent)                as operator_agent
    from {{ ref('stg_ons__generation_capacity') }}
    where plant_type = 'wind'
    group by plant_ceg

),

capacity_check as (

    -- Share of intervals where the plant produced more than 110% of its listed capacity.
    -- Above 1% the capacity table is probably missing some of the plant's units.
    select
        plant_ceg,
        avg(is_generation_above_capacity::int) as share_intervals_above_capacity
    from {{ ref('fct_plant_halfhour') }}
    group by plant_ceg

),

final as (

    select
        latest.plant_ceg,
        latest.plant_ons_id,
        latest.plant_name,
        latest.complex_ons_id,
        latest.complex_name,
        latest.is_standalone_plant,
        latest.subsystem_code,
        latest.state_code,
        latest.operation_mode,
        units.owner_agent,
        units.operator_agent,

        units.installed_capacity_mw,
        units.generating_units,
        units.first_operation_date,
        units.last_operation_date,
        latest.first_data_date,
        latest.last_data_date,

        capacity_check.share_intervals_above_capacity,
        capacity_check.share_intervals_above_capacity > 0.01 as has_suspect_capacity

    from latest
    left join units using (plant_ceg)
    left join capacity_check using (plant_ceg)

)

select * from final
