{{ config(materialized='table') }}

-- Installed capacity of each wind plant on each day.
-- ONS publishes capacity per generating unit with its commercial operation date, so a plant
-- that added units over time has a lower capacity before the new units started.

with units as (

    select
        plant_ceg,
        effective_capacity_mw,
        commercial_operation_date,
        decommissioning_date
    from {{ ref('stg_ons__generation_capacity') }}
    where plant_type = 'wind'

),

date_range as (

    select
        min(interval_start_at)::date as first_day,
        max(interval_start_at)::date as last_day
    from {{ ref('stg_ons__wind_plant_halfhour') }}

),

days as (

    select unnest(generate_series(first_day, last_day, interval 1 day))::date as capacity_date
    from date_range

),

capacity as (

    select
        units.plant_ceg,
        days.capacity_date,
        sum(units.effective_capacity_mw)   as installed_capacity_mw,
        count(*)                           as operating_units
    from units
    inner join days
        on units.commercial_operation_date <= days.capacity_date
       and (units.decommissioning_date is null or units.decommissioning_date > days.capacity_date)
    group by all

)

select * from capacity
