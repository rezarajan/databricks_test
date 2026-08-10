{#
  Grain: child (one row per children_id). bronze_adm.lb_parent_portal_history
  is application-grain (one row per applications_id), so a child with
  multiple applications (siblings applying in different years, transfers,
  amendments) appears on multiple rows with an IDENTICAL children_* payload
  each time -- dedupe to one row per child AFTER CDC-resolving the
  application rows, per the "CDF dedupe subtlety" note in the mission brief:
  resolve applications_id -> is_current FIRST, then row_number() over
  children_id ordered by children_updated_at desc.

  *** PII / SENSITIVE-DATA WARNING ***: this model carries the child's
  date_of_birth, ethnicity, religion, and income_bracket VERBATIM (silver
  preserves source fidelity -- nothing is masked or dropped here), plus ~70
  redacted-at-export TEXT columns kept only for schema parity with the
  operational dump (see models/staging/sources_admissions.yml's header
  comment -- they are already all-NULL at bronze, so "keeping" them costs
  nothing but a passthrough cast). The `silver` schema is granted to
  `edu-admins` ONLY. No gold/pub model may EVER select date_of_birth (gold
  derives only birth_year/age_band -- see dim_child) or ethnicity/religion/
  income_bracket at child grain (aggregate-only, if ever surfaced at all).
  If you are building a gold/pub model and are tempted to `select
  date_of_birth` / `ethnicity` / `religion` / `income_bracket` from this
  model: DON'T -- see docs/analytics-catalog.md-style guidance and
  macros/pii_guard.sql, which will fail the build if you do anyway.
#}

with source as (

    {{ bronze_source('parent_portal', source_name='bronze_adm', pg_schema='admissions') }}

),

ranked as (

    select
        *,
        {{ cdc_rank(['applications_id']) }} as _cdc_rn
    from source

),

current_apps as (

    select * from ranked
    where {{ cdc_is_current() }}

),

deduped as (

    select
        *,
        row_number() over (
            partition by children_id
            order by children_updated_at desc
        ) as _child_rn
    from current_apps

)

select
    cast(children_id as {{ dbt.type_string() }}) as child_id,
    cast(children_guardian_id as {{ dbt.type_string() }}) as guardian_id,
    cast(children_sex as {{ dbt.type_string() }}) as sex,
    cast(children_residency as {{ dbt.type_string() }}) as residency,
    cast(children_nationality as {{ dbt.type_string() }}) as nationality,
    cast(children_country_of_birth as {{ dbt.type_string() }}) as country_of_birth,
    cast(children_primary_language as {{ dbt.type_string() }}) as primary_language,
    cast(children_household as {{ dbt.type_string() }}) as household,
    cast(children_childcare as {{ dbt.type_string() }}) as childcare,
    cast(children_nsdsl_meal_preference as {{ dbt.type_string() }}) as nsdsl_meal_preference,
    cast(children_relationship_to_child as {{ dbt.type_string() }}) as relationship_to_child,
    cast(children_school_level as {{ dbt.type_string() }}) as school_level,
    -- *** PII -- date_of_birth ***. children_date_of_birth is a TEXT column
    -- at bronze landing (free-text-entered source form), so a plain
    -- `cast(... as date)` is not safe -- try_cast (ANSI-portable on both
    -- Trino and Databricks/Spark SQL, returns NULL rather than erroring the
    -- whole build on an unparseable value) is used instead. date_of_birth_raw
    -- keeps the untouched source text alongside for fidelity/audit even when
    -- the parsed date is NULL -- silver never silently drops a value a test
    -- can't see.
    try_cast(children_date_of_birth as date) as date_of_birth,
    cast(children_date_of_birth as {{ dbt.type_string() }}) as date_of_birth_raw,
    -- *** Sensitive (aggregate-only downstream) ***
    cast(children_ethnicity as {{ dbt.type_string() }}) as ethnicity,
    cast(children_religion as {{ dbt.type_string() }}) as religion,
    cast(children_income_bracket as {{ dbt.type_string() }}) as income_bracket,
    cast(children_highest_household_education as {{ dbt.type_string() }}) as highest_household_education,
    cast(children_created_at as {{ timestamp_tz_type() }}) as created_at,
    cast(children_updated_at as {{ timestamp_tz_type() }}) as updated_at,
    cast(children_deleted_at as {{ timestamp_tz_type() }}) as deleted_at,
    -- Redacted-at-export TEXT columns (all NULL) -- kept verbatim for
    -- schema parity with the operational dump, per
    -- models/staging/sources_admissions.yml's header comment. Direct
    -- identifiers:
    cast(children_first_name as {{ dbt.type_string() }}) as first_name,
    cast(children_last_name as {{ dbt.type_string() }}) as last_name,
    cast(children_other_name as {{ dbt.type_string() }}) as other_name,
    cast(children_profile_photo as {{ dbt.type_string() }}) as profile_photo,
    cast(children_student_email as {{ dbt.type_string() }}) as student_email,
    cast(children_temp_email_password as {{ dbt.type_string() }}) as temp_email_password,
    cast(children_birth_certificate_pin as {{ dbt.type_string() }}) as birth_certificate_pin,
    cast(children_birth_certificate_attachment as {{ dbt.type_string() }}) as birth_certificate_attachment,
    cast(children_legal_guardian_attachment as {{ dbt.type_string() }}) as legal_guardian_attachment,
    cast(children_immunisation_attachment as {{ dbt.type_string() }}) as immunisation_attachment,
    -- Redacted-at-export TEXT columns -- medical/behavioral/case-history:
    cast(children_immunisation_status as {{ dbt.type_string() }}) as immunisation_status,
    cast(children_vaccines as {{ dbt.type_string() }}) as vaccines,
    cast(children_ecce as {{ dbt.type_string() }}) as ecce,
    cast(children_ecce_name as {{ dbt.type_string() }}) as ecce_name,
    cast(children_ecce_address as {{ dbt.type_string() }}) as ecce_address,
    cast(children_amendments as {{ dbt.type_string() }}) as amendments,
    cast(children_place_of_birth as {{ dbt.type_string() }}) as place_of_birth,
    cast(children_previous_ecce as {{ dbt.type_string() }}) as previous_ecce,
    cast(children_why_removed as {{ dbt.type_string() }}) as why_removed,
    cast(children_primary_language_specified as {{ dbt.type_string() }}) as primary_language_specified,
    cast(children_who_disciplines as {{ dbt.type_string() }}) as who_disciplines,
    cast(children_how_disciplined as {{ dbt.type_string() }}) as how_disciplined,
    cast(children_centre_discipline as {{ dbt.type_string() }}) as centre_discipline,
    cast(children_blood_type as {{ dbt.type_string() }}) as blood_type,
    cast(children_type_of_birth as {{ dbt.type_string() }}) as type_of_birth,
    cast(children_walked_at as {{ dbt.type_string() }}) as walked_at,
    cast(children_talked_at as {{ dbt.type_string() }}) as talked_at,
    cast(children_toilet_training_at as {{ dbt.type_string() }}) as toilet_training_at,
    cast(children_toilet_trained as {{ dbt.type_string() }}) as toilet_trained,
    cast(children_indicates_toilet as {{ dbt.type_string() }}) as indicates_toilet,
    cast(children_diarrhoea as {{ dbt.type_string() }}) as diarrhoea,
    cast(children_diarrhoea_frequency as {{ dbt.type_string() }}) as diarrhoea_frequency,
    cast(children_constipation as {{ dbt.type_string() }}) as constipation,
    cast(children_constipation_frequency as {{ dbt.type_string() }}) as constipation_frequency,
    cast(children_bowel_time as {{ dbt.type_string() }}) as bowel_time,
    cast(children_significant_medical_condition as {{ dbt.type_string() }}) as significant_medical_condition,
    cast(children_allergies_medical_list as {{ dbt.type_string() }}) as allergies_medical_list,
    cast(children_other_medical_list as {{ dbt.type_string() }}) as other_medical_list,
    cast(children_on_insulin as {{ dbt.type_string() }}) as on_insulin,
    cast(children_on_medication as {{ dbt.type_string() }}) as on_medication,
    cast(children_medication_type as {{ dbt.type_string() }}) as medication_type,
    cast(children_medication_frequency as {{ dbt.type_string() }}) as medication_frequency,
    cast(children_is_screened as {{ dbt.type_string() }}) as is_screened,
    cast(children_disability_program_specified as {{ dbt.type_string() }}) as disability_program_specified,
    cast(children_last_physical_date as {{ dbt.type_string() }}) as last_physical_date,
    cast(children_ill_behavior as {{ dbt.type_string() }}) as ill_behavior,
    cast(children_physician_name as {{ dbt.type_string() }}) as physician_name,
    cast(children_physician_contact as {{ dbt.type_string() }}) as physician_contact,
    cast(children_clinic as {{ dbt.type_string() }}) as clinic,
    cast(children_medical_release as {{ dbt.type_string() }}) as medical_release,
    cast(children_special_needs as {{ dbt.type_string() }}) as special_needs,
    cast(children_can_feed_self as {{ dbt.type_string() }}) as can_feed_self,
    cast(children_is_weaned as {{ dbt.type_string() }}) as is_weaned,
    cast(children_special_diet as {{ dbt.type_string() }}) as special_diet,
    cast(children_special_diet_specified as {{ dbt.type_string() }}) as special_diet_specified,
    cast(children_nsdsl_cannot_eat_foods as {{ dbt.type_string() }}) as nsdsl_cannot_eat_foods,
    cast(children_nsdsl_cannot_eat_other as {{ dbt.type_string() }}) as nsdsl_cannot_eat_other,
    cast(children_nsdsl_has_serious_illness as {{ dbt.type_string() }}) as nsdsl_has_serious_illness,
    cast(children_nsdsl_serious_illness_names as {{ dbt.type_string() }}) as nsdsl_serious_illness_names,
    cast(children_nsdsl_is_vegetarian as {{ dbt.type_string() }}) as nsdsl_is_vegetarian,
    cast(children_good_appetite as {{ dbt.type_string() }}) as good_appetite,
    cast(children_chews_non_food as {{ dbt.type_string() }}) as chews_non_food,
    cast(children_trouble_chewing as {{ dbt.type_string() }}) as trouble_chewing,
    cast(children_naps as {{ dbt.type_string() }}) as naps,
    cast(children_nap_time as {{ dbt.type_string() }}) as nap_time,
    cast(children_previous_group_experience as {{ dbt.type_string() }}) as previous_group_experience,
    cast(children_group_experience_reaction as {{ dbt.type_string() }}) as group_experience_reaction,
    cast(children_interests as {{ dbt.type_string() }}) as interests,
    cast(children_fears as {{ dbt.type_string() }}) as fears,
    cast(children_special_family_circumstance as {{ dbt.type_string() }}) as special_family_circumstance,
    cast(children_special_family_circumstance_details as {{ dbt.type_string() }}) as special_family_circumstance_details,
    cast(children_has_parental_status as {{ dbt.type_string() }}) as has_parental_status,
    cast(children_parental_statuses as {{ dbt.type_string() }}) as parental_statuses,
    cast(children_parental_status_remark as {{ dbt.type_string() }}) as parental_status_remark,
    cast(children_ethnicity_specified as {{ dbt.type_string() }}) as ethnicity_specified,
    cast(children_medical_condition_list as {{ dbt.type_string() }}) as medical_condition_list,
    cast(children_disability_types as {{ dbt.type_string() }}) as disability_types,
    cast(children_disability_programs as {{ dbt.type_string() }}) as disability_programs,
    _cdc_extracted_at as _cdc_loaded_at
from deduped
where _child_rn = 1
