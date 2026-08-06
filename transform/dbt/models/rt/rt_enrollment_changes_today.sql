{{ config(enabled=(target.type == 'databricks')) }}

{#
  DATABRICKS-ONLY (docs/analytics-catalog.md §7, dashboard 10 "Live
  Operations"). Today's enrollment inserts/updates/deletes by district,
  straight off Lakebase CDF -- see rt_attendance_today.sql's header for why
  this reads the raw source rather than fct_enrollment. change_type counts
  distinguish new enrollments (insert) from status/withdrawal updates
  (update_postimage); deletes are rare/hard-delete admin corrections,
  tracked separately too. "Today" = current_date() against _timestamp (CDF
  processing time), not enrolled_on (a transfer processed today may carry an
  enrolled_on from an earlier date).
#}

with today_changes as (

    select
        e.*,
        sch.district_id,
        d.district_name
    from {{ source('bronze_lb', 'lb_enrollments_history') }} e
    left join {{ ref('dim_school') }} sch on e.school_id = sch.school_id
    left join {{ ref('dim_district') }} d on sch.district_id = d.district_id
    where e._pg_change_type != 'update_preimage'
      and cast(e._timestamp as date) = current_date()

)

select
    district_id,
    district_name,
    sum(case when _pg_change_type = 'insert' then 1 else 0 end) as new_enrollments,
    sum(case when _pg_change_type = 'update_postimage' then 1 else 0 end) as updated_enrollments,
    sum(case when _pg_change_type = 'delete' then 1 else 0 end) as deleted_enrollments,
    count(*) as total_changes,
    max(_timestamp) as last_change_time
from today_changes
group by district_id, district_name
