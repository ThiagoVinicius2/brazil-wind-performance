-- One row per calendar day covered by the loaded data.
-- Lets a dashboard group by month, quarter or weekday without date functions.

with date_range as (

    select
        min(interval_start_at)::date as first_day,
        max(interval_start_at)::date as last_day
    from {{ ref('stg_ons__wind_plant_halfhour') }}

),

days as (

    select unnest(generate_series(first_day, last_day, interval 1 day))::date as date_day
    from date_range

),

final as (

    select
        date_day,
        extract(year from date_day)::int                as year,
        extract(quarter from date_day)::int             as quarter,
        extract(month from date_day)::int               as month,
        strftime(date_day, '%Y-%m')                     as year_month,
        date_trunc('month', date_day)::date             as month_start_date,
        strftime(date_day, '%B')                        as month_name,
        extract(day from date_day)::int                 as day_of_month,
        extract(isodow from date_day)::int              as day_of_week,   -- 1 = Monday ... 7 = Sunday
        strftime(date_day, '%A')                        as day_name,
        extract(isodow from date_day) in (6, 7)         as is_weekend,
        date_day = last_day(date_day)                   as is_month_end
    from days

)

select * from final
