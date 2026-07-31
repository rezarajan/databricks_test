{#
  Business rules (documented here, the single place they are defined for the
  silver layer; reused downstream via these boolean flags -- never re-derived
  from raw status_code again):
    - is_valid_status: status_code is one of P/A/L/E (var attendance_valid_status_codes).
    - is_present: status_code is 'P' (present) OR 'L' (late-but-attended) --
      i.e. the student was physically at school. 'E' (excused absence) and
      'A' (unexcused absence) are NOT counted present.
    - is_late_arriving: the event was recorded more than
      var('attendance_late_arrival_days') days after attendance_date
      (late-arriving CDC record, not to be confused with status_code='L').
#}

with source as (

    {{ bronze_source('attendance_events', loaded_at_column='updated_at') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['attendance_id']) }} as _cdc_rn
    from source

),

current_rows as (

    select * from ranked
    where {{ cdc_is_current() }}

),

students as (

    select student_id from {{ ref('stg_sis__students') }}

),

flagged as (

    select
        a.*,
        (s.student_id is null) as is_orphan_student,
        (a.status in {{ "('" ~ var('attendance_valid_status_codes') | join("','") ~ "')" }}) as is_valid_status,
        (a.status in {{ "('" ~ var('attendance_present_status_codes') | join("','") ~ "')" }}) as is_present,
        -- portable "date + N days": dbt-core's built-in cross-db dispatch
        -- macro (trino__dateadd -> date_add('day', n, x); databricks__dateadd
        -- -> timestampadd(day, n, x) / spark date_add fallback) rather than
        -- Trino's `interval 'n' day` literal syntax.
        (cast(a.recorded_at as date) > {{ dbt.dateadd('day', var('attendance_late_arrival_days'), 'a.attendance_date') }}) as is_late_arriving,
        -- duplicate_record DQ case: distinct surrogate rows sharing the same
        -- natural key (student_id, attendance_date, class_id). Flagged, never
        -- dropped; exactly one row per natural key is left unflagged so
        -- downstream facts can exclude duplicates deterministically.
        case
            when row_number() over (
                partition by a.student_id, a.attendance_date, a.class_id
                order by a.recorded_at desc, a.attendance_id desc
            ) > 1
            then true
            else false
        end as is_duplicate
    from current_rows a
    left join students s on a.student_id = s.student_id

)

select
    cast(attendance_id as bigint) as attendance_id,
    cast(student_id as bigint) as student_id,
    cast(class_id as bigint) as class_id,
    cast(school_id as bigint) as school_id,
    cast(attendance_date as date) as attendance_date,
    -- renamed from source `status`: clearer that this is a code, not free text
    cast(status as {{ dbt.type_string() }}) as status_code,
    cast(recorded_at as {{ timestamp_tz_type() }}) as recorded_at,
    cast(created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(updated_at as {{ timestamp_tz_type() }}) as updated_at,
    is_valid_status,
    is_present,
    is_late_arriving,
    is_duplicate,
    is_orphan_student,
    _cdc_extracted_at as _cdc_loaded_at
from flagged
