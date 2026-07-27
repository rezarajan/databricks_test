-- Grain: grade_level x attendance_date (national, across all schools/districts).

with attendance as (

    select * from {{ ref('fct_attendance') }}

),

classes as (

    select class_id, grade_level from {{ ref('dim_class') }}

)

select
    c.grade_level,
    a.attendance_date,
    {{ metric_present_count('a.is_present') }} as present_count,
    {{ metric_absent_count('a.status_code') }} as absent_count,
    sum(case when a.status_code = 'L' then 1 else 0 end) as late_count,
    sum(case when a.status_code = 'E' then 1 else 0 end) as excused_count,
    count(*) as recorded_count,
    {{ metric_attendance_rate(
        metric_present_count('a.is_present'),
        'count(*)'
    ) }} as attendance_rate
from attendance a
inner join classes c on a.class_id = c.class_id
group by c.grade_level, a.attendance_date
