{#
  Grain: child (one row per child_id). PII-FREE BY CONSTRUCTION: reads
  stg_adm__children.date_of_birth in a CTE purely to derive birth_year/
  age_band (mirrors stg_sis__students.home_latitude's usage pattern in
  mart_student_school_distance -- read as a derivation input, never
  selected into the final output). Raw date_of_birth/date_of_birth_raw are
  NOT columns of this model; macros/pii_guard.sql's on-run-end check would
  fail the build if they ever were.

  Also deliberately EXCLUDES ethnicity/religion/income_bracket -- sensitive
  socio-demographic attributes that stay aggregate-only (if ever surfaced at
  all), never at child row grain in gold.

  Age anchor: the fixed calendar date 2026-08-06 (the date the source CSVs
  were exported -- priv/schools_202608061417.csv /
  priv/parent_portal_202608061431.csv), NOT current_date -- a literal,
  deterministic anchor keeps birth_year/age_band stable across every rebuild
  of this static export, matching the "deterministic" standard the rest of
  this platform holds datagen/seeding to.

  age_years uses plain extract()-based year arithmetic (ANSI, portable on
  both Trino and Databricks/Spark SQL) rather than Trino's 3-arg
  `date_diff(unit, ...)`, which has no equivalent signature on Databricks.
  date_of_birth is NULLABLE (a documented handful of source date strings
  don't parse -- see stg_adm__children.sql/date_of_birth's column
  description); age_years/age_band propagate NULL rather than guessing.
#}

with children as (

    select
        child_id,
        sex,
        residency,
        nationality,
        country_of_birth,
        primary_language,
        school_level,
        household,
        childcare,
        nsdsl_meal_preference,
        relationship_to_child,
        date_of_birth
    from {{ ref('stg_adm__children') }}

),

aged as (

    select
        *,
        cast(extract(year from date_of_birth) as bigint) as birth_year,
        case
            when date_of_birth is null then null
            else
                extract(year from cast('2026-08-06' as date)) - extract(year from date_of_birth)
                - (
                    case
                        when
                            extract(month from cast('2026-08-06' as date)) * 100 + extract(day from cast('2026-08-06' as date))
                            < extract(month from date_of_birth) * 100 + extract(day from date_of_birth)
                        then 1
                        else 0
                    end
                )
        end as age_years
    from children

)

select
    child_id,
    sex,
    residency,
    nationality,
    country_of_birth,
    primary_language,
    school_level,
    household,
    childcare,
    nsdsl_meal_preference,
    relationship_to_child,
    birth_year,
    case
        when age_years is null then null
        when age_years < 3 then 'under 3'
        when age_years <= 4 then '3-4'
        when age_years <= 6 then '5-6'
        when age_years <= 8 then '7-8'
        else '9+'
    end as age_band
from aged
