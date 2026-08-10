{#
  CDC-resolution helpers shared by every staging model, per
  platform/contracts/cdc-envelope.md: "latest state of a row = greatest
  (_cdc_lsn, _cdc_extracted_at) per source primary key."

  Usage in a staging model (macros/bronze_source.sql supplies `source`):

    with source as (
        {{ bronze_source('students') }}
    ),
    ranked as (
        select *, {{ cdc_rank(['student_id']) }} as _cdc_rn
        from source
    ),
    current_rows as (
        select * from ranked where {{ cdc_is_current('_cdc_rn') }}
    )
    select ... from current_rows

  Kept as plain ANSI SQL (row_number window function) rather than an
  engine-specific QUALIFY clause so the same macro works unchanged if a
  Databricks/Spark target is added later.
#}

{% macro cdc_rank(partition_by_columns) -%}
    row_number() over (
        partition by {{ partition_by_columns | join(', ') }}
        order by _cdc_lsn desc, _cdc_extracted_at desc
    )
{%- endmacro %}

{% macro cdc_is_current(rank_column='_cdc_rn', op_column='_cdc_op') -%}
    {{ rank_column }} = 1 and {{ op_column }} != 'd'
{%- endmacro %}
