{#
  Grain: guardian (one row per guardian_id). PII-FREE BY CONSTRUCTION: no
  address/city/login-timestamp columns, and email_verified is derived from
  email_verified_at (`is not null`) rather than exposing the raw timestamp.
  has_geodata is a cheap existence flag against stg_adm__geodata -- never
  the coordinates themselves.
#}

with guardians as (

    select
        guardian_id,
        sex,
        residency,
        nationality,
        education,
        personal_identification_number_type,
        profile_completed,
        email_verified_at
    from {{ ref('stg_adm__guardians') }}

),

geodata_presence as (

    select distinct guardian_id
    from {{ ref('stg_adm__geodata') }}

)

select
    g.guardian_id,
    g.sex,
    g.residency,
    g.nationality,
    g.education,
    g.personal_identification_number_type,
    g.profile_completed,
    (g.email_verified_at is not null) as email_verified,
    (gp.guardian_id is not null) as has_geodata
from guardians g
left join geodata_presence gp on g.guardian_id = gp.guardian_id
