{{ config(enabled=(target.type == 'databricks')) }}

{#
  DATABRICKS-ONLY (docs/analytics-catalog.md §7, dashboard 10 "Live
  Operations"). Reads Lakebase CDF history directly (models/staging/
  sources_lakebase.yml) rather than a batch-materialized fct_attendance, so
  today's attendance capture is minutes-fresh, not tied to the next
  `dbt build`. "Today" = current_date(). Latest state per attendance_id =
  max(_sort_by), excluding deletes and update_preimage rows -- the same
  "latest wins" contract macros/cdc.sql encodes, inlined here (rather than
  routed through bronze_source()/stg_sis__attendance_events) because this
  view must read the RAW Lakebase source at query time for intraday
  freshness; staging models only refresh on the next batch dbt run.

  "Today" is the LATEST attendance_date present in the feed, not
  current_date(): the generated calendar only contains school days (and a
  demo `just lakebase-tick` advances one school day past the seed end), so
  keying on wall-clock current_date() renders the dashboard permanently
  empty on weekends/holidays/any day the demo isn't ticked. The latest
  school day is exactly what a "this morning's capture" wall shows once
  ticks flow, and it is still minutes-fresh: a tick's rows appear here
  ~15 s after they land in Lakebase.

  enrolled_count denominator: the most recent academic_year row on
  mart_metrics_attendance_school (not itself intraday-fresh) -- the best
  "today's roster size" available without a second Lakebase read; documented
  as approximate on the rare day a student's very first enrollment lands
  after the batch pipeline's last run.
#}

with today_events as (

    select
        *,
        row_number() over (
            partition by attendance_id
            order by _sort_by desc
        ) as _rn
    from {{ source('bronze_lb', 'lb_attendance_events_history') }}
    where _pg_change_type != 'update_preimage'
      and cast(attendance_date as date) = (
          select max(cast(attendance_date as date))
          from {{ source('bronze_lb', 'lb_attendance_events_history') }}
      )

),

latest_today as (

    select * from today_events
    where _rn = 1
      and _pg_change_type != 'delete'

),

captured_by_school as (

    select
        school_id,
        count(distinct student_id) as captured_students,
        max(_timestamp) as last_event_time
    from latest_today
    group by school_id

),

-- mart_metrics_attendance_school is school x academic_year; de-dupe down to
-- one row per school (most recent academic_year) as the roster driver.
schools_current as (

    select
        school_id,
        school_name,
        district_id,
        district_name,
        enrolled_count,
        row_number() over (partition by school_id order by academic_year desc) as _rn
    from {{ ref('mart_metrics_attendance_school') }}

)

select
    s.school_id,
    s.school_name,
    s.district_id,
    s.district_name,
    coalesce(c.captured_students, 0) as captured_students,
    s.enrolled_count,
    case when s.enrolled_count > 0
         then cast(coalesce(c.captured_students, 0) as double) / s.enrolled_count
         else null end as capture_rate,
    c.last_event_time
from schools_current s
left join captured_by_school c on s.school_id = c.school_id
where s._rn = 1
