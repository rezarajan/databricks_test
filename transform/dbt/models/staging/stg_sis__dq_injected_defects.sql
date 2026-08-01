{#
  This is an append-only ground-truth audit log written once by datagen at
  seed time (not a mutable operational entity), so unlike the other staging
  models it is NOT run through CDC latest-row-per-PK resolution -- every
  injected-defect row is kept. It is read in full by
  dq.dq_source_defect_summary to reconcile "injected" vs "found" counts.
#}

with source as (

    {{ bronze_source('dq_injected_defects', loaded_at_column='injected_at') }}

)

select
    cast(defect_type as {{ dbt.type_string() }}) as defect_type,
    cast(table_name as {{ dbt.type_string() }}) as table_name,
    cast(record_pk as {{ dbt.type_string() }}) as record_pk,
    cast(note as {{ dbt.type_string() }}) as note,
    cast(injected_at as {{ timestamp_tz_type() }}) as injected_at,
    _cdc_extracted_at as _cdc_loaded_at
from source
where _cdc_op != 'd'
