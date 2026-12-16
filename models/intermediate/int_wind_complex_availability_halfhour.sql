-- Availability of each wind complex in each 30-minute interval.
-- ONS publishes available capacity only per complex, so availability is measured here:
--   availability = complex available MW / sum of installed MW of the plants in it at that instant
-- It is left null (not trusted) when:
--   * any plant in the complex has suspect capacity (see dim_plant.has_suspect_capacity), or
--   * available MW exceeds installed MW by more than 5% (the capacity table misses units).

with plant_halfhour as (

    select
        fct.complex_ons_id,
        fct.interval_start_at,
        fct.installed_capacity_mw,
        fct.complex_available_capacity_mw,
        dim.has_suspect_capacity
    from {{ ref('fct_plant_halfhour') }} as fct
    inner join {{ ref('dim_plant') }} as dim using (plant_ceg)

),

complex as (

    select
        complex_ons_id,
        interval_start_at,
        sum(installed_capacity_mw)              as installed_capacity_mw,
        any_value(complex_available_capacity_mw) as available_capacity_mw,
        bool_or(has_suspect_capacity)           as has_suspect_capacity,
        count(*)                                as plants
    from plant_halfhour
    group by complex_ons_id, interval_start_at

)

select
    *,
    case
        when has_suspect_capacity then null
        when available_capacity_mw > installed_capacity_mw * 1.05 then null
        else available_capacity_mw / nullif(installed_capacity_mw, 0)
    end as availability_ratio
from complex
