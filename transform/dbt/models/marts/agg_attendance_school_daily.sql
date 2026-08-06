{{ config(post_hook="{{ apply_school_row_filter() }}") }}

-- Grain: school x attendance_date. school_name/district_name denormalized on
-- so this mart can carry its own Unity Catalog row filter
-- (macros/row_filters.sql's school_row_filter, ON (district_name, school_name)).
-- (post_hook wired via SQL-file config() -- macros aren't reliably available
-- when a .yml properties file's `config:` block is rendered, unlike a
-- model's own compiled Jinja context.)

with schools as (

    select
        s.school_id,
        s.school_name,
        s.district_id,
        d.district_name
    from {{ ref('dim_school') }} s
    left join {{ ref('dim_district') }} d on s.district_id = d.district_id

)

select
    a.school_id,
    sch.school_name,
    sch.district_id,
    sch.district_name,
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
from {{ ref('fct_attendance') }} a
inner join schools sch on a.school_id = sch.school_id
group by a.school_id, sch.school_name, sch.district_id, sch.district_name, a.attendance_date
