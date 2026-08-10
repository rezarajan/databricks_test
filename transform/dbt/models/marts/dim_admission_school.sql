{#
  Grain: school (one row per school_id). No RLS post_hook -- admissions
  marts are not part of the sis.* row-level-security model (per mission
  instructions, do NOT add district_row_filter/school_row_filter here).

  Deliberately excludes telephone_number/email/address (org contact stays
  in silver -- stg_adm__schools) even though those columns are not personal
  PII; this mart's column set is intentionally narrow for the admissions
  reporting surface.

  GEO ENRICHMENT (gold-layer fix of a documented source gap): the export
  populates city / regional_corporation / constituency for only ~113 of
  639 schools, while ~623 carry coordinates. Silver preserves that gap
  verbatim (bronze/silver fidelity); HERE each missing attribute is
  inferred from the school's nearest labeled peer (haversine on the
  parsed coordinates, per-attribute donor sets -- a school only donates
  attributes it actually has). T&T administrative areas are contiguous
  regions, so nearest-labeled-neighbor is a reasonable PoC-grade proxy
  for point-in-polygon against official boundaries; swap in real boundary
  polygons if precision ever matters. Donors are CONSTRAINED to the same
  education_district (always populated): without this, every Tobago
  school inherited "Sangre Grande Regional Corporation" from the nearest
  donor across the sea -- caught in live verification. Where a district
  has no labeled donor for an attribute the value stays NULL, which is
  genuinely correct for e.g. regional_corporation in Tobago (governed by
  the Tobago House of Assembly, not a regional corporation).
  `location_inferred` flags rows where at least one of the three came
  from a donor rather than the source. Schools with no coordinates
  (16 in the export) cannot be enriched and keep NULLs.
#}

with schools as (

    select * from {{ ref('stg_adm__schools') }}

),

{% for attr in ['city', 'regional_corporation', 'constituency'] %}
nearest_{{ attr }} as (

    select school_id, donor_value as inferred_{{ attr }}
    from (
        select
            s.school_id,
            d.{{ attr }} as donor_value,
            row_number() over (
                partition by s.school_id
                order by {{ haversine_km(
                    's.school_latitude', 's.school_longitude',
                    'd.school_latitude', 'd.school_longitude'
                ) }}
            ) as rn
        from schools s
        join schools d
          on d.{{ attr }} is not null
         and d.education_district = s.education_district
         and d.school_latitude is not null
         and d.school_longitude is not null
         and d.school_id <> s.school_id
        where s.{{ attr }} is null
          and s.school_latitude is not null
          and s.school_longitude is not null
    )
    where rn = 1

),
{% endfor %}

final as (

    select
        s.school_id,
        s.school_name,
        s.sea_code,
        s.ecce_code,
        s.school_type,
        s.education_district,
        s.authority,
        s.denominational_board,
        coalesce(s.city, nc.inferred_city) as city,
        coalesce(s.regional_corporation, nrc.inferred_regional_corporation)
            as regional_corporation,
        coalesce(s.constituency, nco.inferred_constituency) as constituency,
        (s.city is null and nc.inferred_city is not null)
            or (s.regional_corporation is null
                and nrc.inferred_regional_corporation is not null)
            or (s.constituency is null and nco.inferred_constituency is not null)
            as location_inferred,
        s.max_intake_capacity,
        s.used_capacity,
        s.enrolled_capacity,
        s.school_longitude,
        s.school_latitude,
        s.created_at,
        s.updated_at
    from schools s
    left join nearest_city nc on nc.school_id = s.school_id
    left join nearest_regional_corporation nrc on nrc.school_id = s.school_id
    left join nearest_constituency nco on nco.school_id = s.school_id

)

select * from final
