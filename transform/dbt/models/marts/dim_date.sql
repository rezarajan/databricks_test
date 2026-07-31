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
    -- ISO day-of-week (1=Mon..7=Sun) on every engine -- see
    -- macros/cross_db/iso_day_of_week.sql for why this can't be a bare
    -- day_of_week()/dayofweek() call (Databricks' dayofweek() is non-ISO).
    cast({{ iso_day_of_week('cast(date_day as date)') }} as integer) as iso_day_of_week,
    -- calendar-year-style label matching sis.classes/assessments.academic_year
    cast(year(cast(date_day as date)) as {{ dbt.type_string() }}) as academic_year,
    case
        when {{ iso_day_of_week('cast(date_day as date)') }} between 1 and 5 then true
        else false
    end as is_school_day
from spine
