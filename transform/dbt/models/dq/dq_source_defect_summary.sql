{#
  Reconciles the datagen ground truth (stg_sis__dq_injected_defects) against
  what the silver/gold DQ flags actually found, by defect_type/table_name.
  This is the visibility layer instructions.md requires: "quality failures
  must be visible and attributable to affected assets" -- not just a pass/fail
  test result, but a countable found-vs-injected reconciliation per defect
  type, powering the Data Quality Superset dashboard.
#}

with injected as (

    select
        defect_type,
        table_name,
        count(*) as injected_count
    from {{ ref('stg_sis__dq_injected_defects') }}
    group by defect_type, table_name

),

found_missing_identifier as (

    select
        'missing_identifier' as defect_type,
        'students' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__students') }}
    where not has_student_code

),

found_duplicate_students as (

    select
        'duplicate_record' as defect_type,
        'students' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__students') }}
    where is_duplicate

),

found_duplicate_attendance as (

    select
        'duplicate_record' as defect_type,
        'attendance_events' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__attendance_events') }}
    where is_duplicate

),

found_invalid_status as (

    select
        'invalid_attendance_status' as defect_type,
        'attendance_events' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__attendance_events') }}
    where not is_valid_status

),

found_orphan_attendance as (

    select
        'orphaned_fk' as defect_type,
        'attendance_events' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__attendance_events') }}
    where is_orphan_student

),

found_orphan_assessment as (

    select
        'orphaned_fk' as defect_type,
        'assessment_results' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__assessment_results') }}
    where is_orphan_student

),

found_late_arriving as (

    select
        'late_arriving' as defect_type,
        'attendance_events' as table_name,
        count(*) as found_count
    from {{ ref('stg_sis__attendance_events') }}
    where is_late_arriving

),

found_district_mismatch as (

    select
        'district_mismatch' as defect_type,
        'schools' as table_name,
        count(*) as found_count
    from {{ ref('dim_school') }}
    where district_mismatch_flag

),

found_all as (

    select * from found_missing_identifier
    union all select * from found_duplicate_students
    union all select * from found_duplicate_attendance
    union all select * from found_invalid_status
    union all select * from found_orphan_attendance
    union all select * from found_orphan_assessment
    union all select * from found_late_arriving
    union all select * from found_district_mismatch

),

found_agg as (

    select
        defect_type,
        table_name,
        sum(found_count) as found_count
    from found_all
    group by defect_type, table_name

)

select
    coalesce(i.defect_type, f.defect_type) as defect_type,
    coalesce(i.table_name, f.table_name) as table_name,
    coalesce(i.injected_count, 0) as injected_count,
    coalesce(f.found_count, 0) as found_count,
    coalesce(f.found_count, 0) - coalesce(i.injected_count, 0) as found_minus_injected
from injected i
full outer join found_agg f
    on i.defect_type = f.defect_type
    and i.table_name = f.table_name
