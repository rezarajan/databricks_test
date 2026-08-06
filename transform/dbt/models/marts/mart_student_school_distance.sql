{{ config(post_hook="{{ apply_school_row_filter() }}") }}

{#
  Grain: student_id x academic_year (docs/analytics-catalog.md §9). Distance
  from each student's home address to (a) their own enrolled school and (b)
  the nearest of ALL schools -- DERIVED VALUES ONLY. home_latitude/
  home_longitude are read from stg_sis__students (silver, PII, admin-only
  grant) purely as haversine_km() inputs and are NEVER selected into the
  output -- see docs/analytics-catalog.md §9 "PII protection" #1 and
  stg_sis__students.sql's header comment. If you are tempted to add a
  home_latitude/home_longitude column to this model: DON'T.

  Representative school-per-year mirrors mart_student_participation's
  enrollment_year CTE (max_by school_id by enrolled_on -- a transferred
  student may have more than one enrollment in a year).

  Nearest-school search is a full cross join against dim_school (~75 schools
  x ~20k student-years =~ 1.5M pairs) -- cheap at this scale on both engines,
  no spatial index needed. Ties broken deterministically by school_id.

  outside_3km_own / outside_3km_any use the fixed 3 km policy threshold from
  docs/analytics-catalog.md §9's executive question ("outside a 3 km radius
  of ANY school"); NULL distance (e.g. orphaned enrollment with no matching
  student row) propagates to NULL flags rather than false/true -- "unknown",
  not "inside".
#}

with enrollment_year as (

    select
        student_id,
        academic_year,
        max_by(school_id, enrolled_on) as school_id
    from {{ ref('fct_enrollment') }}
    group by student_id, academic_year

),

students as (

    select
        student_id,
        student_code,
        gender,
        home_latitude,
        home_longitude
    from {{ ref('stg_sis__students') }}

),

schools as (

    select
        school_id,
        school_name,
        district_id,
        latitude,
        longitude
    from {{ ref('dim_school') }}

),

districts as (

    select district_id, district_name
    from {{ ref('dim_district') }}

),

student_year as (

    select
        ey.student_id,
        ey.academic_year,
        ey.school_id as own_school_id,
        st.student_code,
        st.gender,
        st.home_latitude,
        st.home_longitude
    from enrollment_year ey
    left join students st on ey.student_id = st.student_id

),

own_school_distance as (

    select
        sy.student_id,
        sy.academic_year,
        sy.own_school_id,
        sc.school_name as own_school_name,
        sc.district_id as own_district_id,
        {{ haversine_km('sy.home_latitude', 'sy.home_longitude', 'sc.latitude', 'sc.longitude') }} as distance_to_own_school_km
    from student_year sy
    left join schools sc on sy.own_school_id = sc.school_id
    where sy.home_latitude is not null and sy.home_longitude is not null

),

nearest_candidates as (

    select
        sy.student_id,
        sy.academic_year,
        sc.school_id as candidate_school_id,
        sc.school_name as candidate_school_name,
        {{ haversine_km('sy.home_latitude', 'sy.home_longitude', 'sc.latitude', 'sc.longitude') }} as candidate_distance_km
    from student_year sy
    cross join schools sc
    where sy.home_latitude is not null and sy.home_longitude is not null

),

nearest_ranked as (

    select
        *,
        row_number() over (
            partition by student_id, academic_year
            order by candidate_distance_km asc, candidate_school_id asc
        ) as _rn
    from nearest_candidates

),

nearest as (

    select
        student_id,
        academic_year,
        candidate_school_name as nearest_school_name,
        candidate_distance_km as distance_to_nearest_school_km
    from nearest_ranked
    where _rn = 1

)

select
    sy.student_id,
    sy.student_code,
    sy.gender,
    osd.own_school_id as school_id,
    osd.own_school_name as school_name,
    d.district_name,
    sy.academic_year,
    osd.distance_to_own_school_km,
    n.distance_to_nearest_school_km,
    n.nearest_school_name,
    case when osd.distance_to_own_school_km is null then null
         else osd.distance_to_own_school_km > 3 end as outside_3km_own,
    case when n.distance_to_nearest_school_km is null then null
         else n.distance_to_nearest_school_km > 3 end as outside_3km_any
from student_year sy
left join own_school_distance osd
    on sy.student_id = osd.student_id and sy.academic_year = osd.academic_year
left join districts d on osd.own_district_id = d.district_id
left join nearest n
    on sy.student_id = n.student_id and sy.academic_year = n.academic_year
