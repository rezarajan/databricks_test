-- Grain: school x attendance_date.

select
    school_id,
    attendance_date,
    {{ metric_present_count('is_present') }} as present_count,
    {{ metric_absent_count('status_code') }} as absent_count,
    sum(case when status_code = 'L' then 1 else 0 end) as late_count,
    sum(case when status_code = 'E' then 1 else 0 end) as excused_count,
    count(*) as recorded_count,
    {{ metric_attendance_rate(
        metric_present_count('is_present'),
        'count(*)'
    ) }} as attendance_rate
from {{ ref('fct_attendance') }}
group by school_id, attendance_date
