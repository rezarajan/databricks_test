{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: school_id x academic_year. One row per school per year: a composite
  performance score (0.6 x normalized avg assessment score + 0.4 x
  normalized attendance rate), ranked nationally and within school_type,
  plus a percentile. Feeds dashboard 6 "School Performance League"
  (docs/analytics-catalog.md §6) -- traditional "prestige" (thriving)
  schools should visibly top both rankings, a tail of struggling schools
  visibly bottom them (carrying the intervention flag).

  Normalization is min-max, against the NATIONAL pool of schools reporting
  a non-null attendance_rate/avg_assessment_pct for that academic_year (both
  already 0-1 fractions at this mart's grain) -- so composite_score is
  comparable across school_types even though rank_within_type only competes
  a school against its own type. percentile is defined so 100 = top
  performer nationally that year, 0 = bottom (100 * (1 - percent_rank())).
#}

with metrics as (

    select
        m.school_id,
        m.school_name,
        m.district_id,
        m.district_name,
        m.academic_year,
        m.enrolled_count,
        m.attendance_rate,
        m.avg_assessment_pct
    from {{ ref('mart_metrics_attendance_school') }} m
    where m.attendance_rate is not null
      and m.avg_assessment_pct is not null

),

schools as (

    select school_id, school_type, school_profile, denomination
    from {{ ref('dim_school') }}

),

interventions as (

    select distinct school_id
    from {{ ref('stg_sis__interventions') }}

),

normalized as (

    select
        me.school_id,
        me.school_name,
        me.district_id,
        me.district_name,
        me.academic_year,
        s.school_type,
        s.school_profile,
        s.denomination,
        me.enrolled_count,
        me.attendance_rate,
        me.avg_assessment_pct,
        (iv.school_id is not null) as has_active_intervention,
        -- NULLIF guards the degenerate case where every school tied that
        -- year (denominator 0 -> would divide by zero); default such a
        -- school to a mid-scale 1.0 so it doesn't silently drop out.
        case
            when max(me.avg_assessment_pct) over (partition by me.academic_year)
               = min(me.avg_assessment_pct) over (partition by me.academic_year)
            then 1.0
            else (me.avg_assessment_pct - min(me.avg_assessment_pct) over (partition by me.academic_year))
                / nullif(
                    max(me.avg_assessment_pct) over (partition by me.academic_year)
                    - min(me.avg_assessment_pct) over (partition by me.academic_year),
                    0
                )
        end as normalized_avg_score,
        case
            when max(me.attendance_rate) over (partition by me.academic_year)
               = min(me.attendance_rate) over (partition by me.academic_year)
            then 1.0
            else (me.attendance_rate - min(me.attendance_rate) over (partition by me.academic_year))
                / nullif(
                    max(me.attendance_rate) over (partition by me.academic_year)
                    - min(me.attendance_rate) over (partition by me.academic_year),
                    0
                )
        end as normalized_attendance_rate
    from metrics me
    left join schools s on me.school_id = s.school_id
    left join interventions iv on me.school_id = iv.school_id

),

scored as (

    select
        *,
        (0.6 * normalized_avg_score + 0.4 * normalized_attendance_rate) as composite_score
    from normalized

)

select
    school_id,
    school_name,
    district_id,
    district_name,
    academic_year,
    school_type,
    school_profile,
    denomination,
    enrolled_count,
    attendance_rate,
    avg_assessment_pct,
    composite_score,
    has_active_intervention,
    -- Explicit bigint cast: rank() is BIGINT on Trino but INT on
    -- Databricks/Spark SQL -- pin one contract-safe type on both engines
    -- rather than relying on an implicit widening cast at INSERT time.
    cast(rank() over (partition by academic_year, school_type order by composite_score desc) as bigint) as rank_within_type,
    cast(rank() over (partition by academic_year order by composite_score desc) as bigint) as national_rank,
    cast(
        100 * (1 - percent_rank() over (partition by academic_year order by composite_score desc))
    as double) as percentile
from scored
