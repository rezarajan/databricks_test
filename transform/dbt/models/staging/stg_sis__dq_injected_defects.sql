{#
  This is an append-only ground-truth audit log written once by datagen at
  seed time (not a mutable operational entity), so unlike the other staging
  models it is NOT run through CDC latest-row-per-PK resolution -- every
  injected-defect row is kept. It is read in full by
  dq.dq_source_defect_summary to reconcile "injected" vs "found" counts.
#}

with source as (

    select * from {{ source('bronze', 'dq_injected_defects') }}

)

select
    cast(defect_type as varchar) as defect_type,
    cast(table_name as varchar) as table_name,
    cast(record_pk as varchar) as record_pk,
    cast(note as varchar) as note,
    cast(injected_at as timestamp(6) with time zone) as injected_at,
    _cdc_extracted_at as _cdc_loaded_at
from source
where _cdc_op != 'd'
