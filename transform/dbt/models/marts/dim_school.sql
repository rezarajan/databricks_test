{#
  district_mismatch_flag surfaces the district_mismatch DQ case: schools'
  own claimed district_id disagrees with the (most recent) row in
  school_district_map. Never resolved silently -- both district_id values
  remain visible for downstream investigation.
#}

with schools as (

    select * from {{ ref('stg_sis__schools') }}

),

map_latest as (

    select
        school_id,
        district_id as mapped_district_id,
        row_number() over (
            partition by school_id
            order by valid_from desc
        ) as _rn
    from {{ ref('stg_sis__school_district_map') }}

),

map_current as (

    select school_id, mapped_district_id
    from map_latest
    where _rn = 1

)

select
    s.school_id,
    s.school_code,
    s.school_name,
    s.district_id,
    m.mapped_district_id,
    s.school_type,
    s.school_profile,
    s.denomination,
    -- Approximate, town-level WGS84 campus coordinates (institutional fact,
    -- NOT PII -- docs/analytics-catalog.md §9). Map layer 1 (all 75 schools)
    -- of the "School Access Map" dashboard reads these directly.
    s.latitude,
    s.longitude,
    s.opened_on,
    -- No mapping row found -> not treated as a confirmed mismatch (nothing to
    -- compare against), documented via the null-safe coalesce below.
    coalesce(s.district_id != m.mapped_district_id, false) as district_mismatch_flag
from schools s
left join map_current m on s.school_id = m.school_id
