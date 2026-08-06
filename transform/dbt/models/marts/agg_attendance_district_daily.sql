{{ config(post_hook="{{ apply_district_row_filter() }}") }}

-- Grain: district x attendance_date. Rolled up from agg_attendance_school_daily
-- (which is itself derived from fct_attendance) via dim_school's own claimed
-- district_id. district_name carried through for this mart's Unity Catalog
-- row filter (macros/row_filters.sql's district_row_filter, ON (district_name)).

with daily as (

    select * from {{ ref('agg_attendance_school_daily') }}

)

select
    d.district_id,
    d.district_name,
    d.attendance_date,
    sum(d.present_count) as present_count,
    sum(d.absent_count) as absent_count,
    sum(d.late_count) as late_count,
    sum(d.excused_count) as excused_count,
    sum(d.recorded_count) as recorded_count,
    {{ metric_attendance_rate('sum(d.present_count)', 'sum(d.recorded_count)') }} as attendance_rate
from daily d
where d.district_id is not null
group by d.district_id, d.district_name, d.attendance_date
