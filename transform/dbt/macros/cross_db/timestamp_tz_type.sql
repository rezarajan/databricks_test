{#
  Cross-engine "instant" timestamp type used for every CDC envelope /
  source audit column (created_at, updated_at, recorded_at, injected_at),
  per platform/contracts/cdc-envelope.md ("_cdc_extracted_at" is
  `timestamp(6) with time zone`).

  - Trino/Iceberg: `timestamp(6) with time zone` -- an explicit instant type
    with microsecond precision.
  - Databricks: plain `timestamp` IS an instant type already (Databricks SQL
    stores TIMESTAMP as UTC-normalized and renders it in the session time
    zone on read -- there is no separate "with time zone" qualifier because
    every TIMESTAMP behaves that way; the equivalent of Trino's naive
    "timestamp without time zone" is Databricks' distinct `TIMESTAMP_NTZ`
    type, which we deliberately do NOT use here). So `timestamp` preserves
    the same instant/UTC-normalized semantics as the Trino column on this
    workspace's DBR SQL version -- confirmed via live cast + read-back
    during the Azure build (see docs/validation/VALIDATION-databricks.md).
  - default: ANSI `timestamp` (closest portable fallback for any future
    engine added via dispatch).
#}

{% macro timestamp_tz_type() -%}
    {{ return(adapter.dispatch('timestamp_tz_type', 'education')()) }}
{%- endmacro %}

{% macro default__timestamp_tz_type() %}
    {{ return('timestamp') }}
{% endmacro %}

{% macro trino__timestamp_tz_type() %}
    {{ return('timestamp(6) with time zone') }}
{% endmacro %}

{% macro databricks__timestamp_tz_type() %}
    {{ return('timestamp') }}
{% endmacro %}
