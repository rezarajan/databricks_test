-- Grain: district x attendance_date. Rolled up from agg_attendance_school_daily
-- (which is itself derived from fct_attendance) via dim_school's own claimed
-- district_id.

with daily as (

    select * from {{ ref('agg_attendance_school_daily') }}

),

schools as (

    select school_id, district_id from {{ ref('dim_school') }}

)

select
    s.district_id,
    d.attendance_date,
    sum(d.present_count) as present_count,
    sum(d.absent_count) as absent_count,
    sum(d.late_count) as late_count,
    sum(d.excused_count) as excused_count,
    sum(d.recorded_count) as recorded_count,
    {{ metric_attendance_rate('sum(d.present_count)', 'sum(d.recorded_count)') }} as attendance_rate
from daily d
inner join schools s on d.school_id = s.school_id
group by s.district_id, d.attendance_date
