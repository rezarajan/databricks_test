{#
  Date spine 2024-01-01 .. 2027-12-31 inclusive (var date_spine_end is the
  exclusive upper bound). school_day flag = Mon-Fri (no holiday calendar in
  scope for this reference implementation).
#}

with spine as (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('" ~ var('date_spine_start') ~ "' as date)",
        end_date="cast('" ~ var('date_spine_end') ~ "' as date)"
    ) }}
)

select
    cast(date_day as date) as date_day,
    cast(year(cast(date_day as date)) as integer) as year_number,
    cast(quarter(cast(date_day as date)) as integer) as quarter_number,
    cast(month(cast(date_day as date)) as integer) as month_number,
    cast(day(cast(date_day as date)) as integer) as day_of_month,
    cast(day_of_week(cast(date_day as date)) as integer) as iso_day_of_week,
    -- calendar-year-style label matching sis.classes/assessments.academic_year
    cast(year(cast(date_day as date)) as varchar) as academic_year,
    case
        when day_of_week(cast(date_day as date)) between 1 and 5 then true
        else false
    end as is_school_day
from spine
