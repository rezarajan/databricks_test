{{ config(enabled=(target.type == 'databricks'), post_hook="{{ apply_district_row_filter() }}") }}

{#
  Grain: h3_cell x academic_year, resolution 8 (~0.7 km edge length)
  (docs/analytics-catalog.md §9). DATABRICKS-ONLY: H3 functions
  (h3_longlatash3/h3_h3tostring/h3_centeraswkt) are a Databricks Runtime
  built-in (H3 library, DBR 11.2+) with no Trino equivalent, mirroring
  models/rt/*.sql's `config(enabled=(target.type == 'databricks'))` guard --
  disabled (parsed, never compiled) on `--target local`.

  Reads stg_sis__students directly for home_latitude/home_longitude (silver,
  PII, admin-only grant) SOLELY to bucket each student into an H3 cell --
  raw coordinates are aggregated away immediately below and never appear in
  the output; only the cell centroid (a fixed grid point, not any home) does.
  This is the one exception the doc's PII section calls out by name: "coords
  allowed here because output is aggregated + suppressed."

  k-suppression (indirect-leakage control): `having count(distinct
  student_id) >= 5` drops any cell with fewer than 5 students BEFORE
  centroid/counts are ever selected -- no single- or few-student cell can
  ever reach the output, so there is no dot-on-a-house inference risk.

  district_name = the DOMINANT district among the cell's students (majority
  vote, ties broken by district_name so the pick is deterministic) -- a cell
  can straddle a district boundary, but this mart's row filter
  (district_row_filter) needs exactly one district value per row.

  Cell coordinates: the MEAN of the member students' home coordinates, NOT
  the geometric H3 cell center. Two reasons (change 2026-08-06): (1) a
  coastal cell's geometric center can sit in the SEA even when every home
  in it is on land -- the map must never paint water; a mean of >=5 on-land
  points is effectively always on land. (2) it is still a k>=5 aggregate at
  ~0.7 km cell scale -- no individual home is recoverable -- so the PII
  posture is unchanged (documented in docs/analytics-catalog.md §9).
  mart_proposed_school_sites inherits these coordinates, keeping proposed
  sites on land too.
#}

with distances as (

    select student_id, academic_year, district_name, outside_3km_any
    from {{ ref('mart_student_school_distance') }}

),

coords as (

    select student_id, home_latitude, home_longitude
    from {{ ref('stg_sis__students') }}
    where home_latitude is not null and home_longitude is not null

),

cells as (

    select
        d.student_id,
        d.academic_year,
        d.district_name,
        d.outside_3km_any,
        c.home_latitude,
        c.home_longitude,
        h3_longlatash3(c.home_longitude, c.home_latitude, 8) as h3_index
    from distances d
    inner join coords c on d.student_id = c.student_id

),

district_counts as (

    select
        h3_index,
        academic_year,
        district_name,
        count(*) as student_n
    from cells
    where district_name is not null
    group by h3_index, academic_year, district_name

),

dominant_district as (

    select
        h3_index,
        academic_year,
        district_name,
        row_number() over (
            partition by h3_index, academic_year
            order by student_n desc, district_name asc
        ) as _rn
    from district_counts

),

agg as (

    select
        h3_index,
        academic_year,
        h3_h3tostring(h3_index) as h3_cell,
        -- Mean of member homes (k>=5 aggregate), not the geometric cell
        -- center -- keeps coastal cells (and downstream proposed sites) on
        -- land. See header.
        avg(home_latitude)  as mean_home_latitude,
        avg(home_longitude) as mean_home_longitude,
        count(distinct student_id) as student_count,
        sum(case when outside_3km_any then 1 else 0 end) as outside_3km_any_count
    from cells
    group by h3_index, academic_year
    having count(distinct student_id) >= 5

)

select
    a.h3_cell,
    a.academic_year,
    cast(a.mean_home_latitude as double)  as latitude,
    cast(a.mean_home_longitude as double) as longitude,
    dd.district_name,
    a.student_count,
    a.outside_3km_any_count
from agg a
left join dominant_district dd
    on a.h3_index = dd.h3_index and a.academic_year = dd.academic_year and dd._rn = 1
