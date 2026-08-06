{{ config(enabled=(target.type == 'databricks'), post_hook="{{ apply_district_row_filter() }}") }}

{#
  Grain: academic_year x proposed_site_rank (top 5 per year)
  (docs/analytics-catalog.md §9 "prediction"). DATABRICKS-ONLY: depends on
  gold.mart_geo_coverage_cells (H3, Databricks-only) and reuses
  haversine_km() over cell centroids.

  Candidate pool = mart_geo_coverage_cells, which is ALREADY k-suppressed
  (>=5 students/cell) -- so every output row here is an aggregate over
  suppressed cells "safe by construction" per the doc's PII section; no
  internal unsuppressed cell data is ever touched by this model.

  GREEDY SELECTION -- DOCUMENTED APPROXIMATION. A true iterative greedy
  ("pick the best remaining candidate, remove everything within 3 km of it,
  repeat") needs procedural looping that a single set-based SQL SELECT can't
  express. This model instead does a single-pass approximation:
    1. Rank all candidate cells by outside_3km_any_count desc (ties broken
       by h3_cell) within each academic_year -- `density_rank`.
    2. Drop any candidate within 3 km of an EXISTING school (no point
       proposing a site that just re-sites one).
    3. Drop any SURVIVING candidate that is within 3 km of another
       surviving candidate with a STRICTLY HIGHER density_rank (i.e. a
       provably-better-ranked neighbour "wins" the local area) -- a
       self anti-join on rank rather than a re-scored iterative pick.
    4. Take the top 5 remaining candidates per academic_year.
  This can, in principle, differ from a true iterative greedy in dense
  clusters where the single-pass rank comparison keeps two candidates that
  a fully iterative algorithm would have merged into one after the first
  pick -- acceptable here given T&T's sparse ~75-school scale and this
  mart's "prediction" framing (a planning input, not a final siting
  decision).
#}

with candidates as (

    select
        h3_cell,
        academic_year,
        district_name,
        latitude,
        longitude,
        outside_3km_any_count,
        row_number() over (
            partition by academic_year
            order by outside_3km_any_count desc, h3_cell asc
        ) as density_rank
    from {{ ref('mart_geo_coverage_cells') }}

),

nearest_school as (

    select
        c.h3_cell,
        c.academic_year,
        min({{ haversine_km('c.latitude', 'c.longitude', 's.latitude', 's.longitude') }}) as nearest_existing_school_km
    from candidates c
    cross join {{ ref('dim_school') }} s
    group by c.h3_cell, c.academic_year

),

far_from_schools as (

    select
        c.*,
        ns.nearest_existing_school_km
    from candidates c
    inner join nearest_school ns
        on c.h3_cell = ns.h3_cell and c.academic_year = ns.academic_year
    where ns.nearest_existing_school_km >= 3

),

blocked_by_higher_ranked as (

    select distinct
        lower_ranked.h3_cell,
        lower_ranked.academic_year
    from far_from_schools lower_ranked
    inner join far_from_schools higher_ranked
        on lower_ranked.academic_year = higher_ranked.academic_year
        and higher_ranked.density_rank < lower_ranked.density_rank
        and {{ haversine_km('lower_ranked.latitude', 'lower_ranked.longitude', 'higher_ranked.latitude', 'higher_ranked.longitude') }} < 3
    where lower_ranked.h3_cell != higher_ranked.h3_cell

),

survivors as (

    select f.*
    from far_from_schools f
    left join blocked_by_higher_ranked b
        on f.h3_cell = b.h3_cell and f.academic_year = b.academic_year
    where b.h3_cell is null

),

ranked_survivors as (

    select
        *,
        -- Explicit bigint cast: row_number() is BIGINT on Trino but INT on
        -- Databricks/Spark SQL (same engine discrepancy mart_school_rankings.sql
        -- documents for rank()) -- pin one contract-safe type since this
        -- column is exposed as the gold contract's proposed_site_rank.
        cast(row_number() over (
            partition by academic_year
            order by outside_3km_any_count desc, h3_cell asc
        ) as bigint) as proposed_site_rank
    from survivors

),

top5 as (

    select * from ranked_survivors
    where proposed_site_rank <= 5

),

underserved_within_3km as (

    select
        t.h3_cell,
        t.academic_year,
        sum(c2.outside_3km_any_count) as underserved_students_within_3km
    from top5 t
    inner join candidates c2
        on t.academic_year = c2.academic_year
        and {{ haversine_km('t.latitude', 't.longitude', 'c2.latitude', 'c2.longitude') }} <= 3
    group by t.h3_cell, t.academic_year

)

select
    t.academic_year,
    t.proposed_site_rank,
    t.h3_cell,
    t.latitude,
    t.longitude,
    t.district_name,
    u.underserved_students_within_3km,
    t.nearest_existing_school_km
from top5 t
left join underserved_within_3km u
    on t.h3_cell = u.h3_cell and t.academic_year = u.academic_year
order by t.academic_year, t.proposed_site_rank
