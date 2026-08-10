{#
  "Instant" timestamp type used for every CDC envelope / source audit column
  (created_at, updated_at, recorded_at, injected_at), per
  platform/contracts/cdc-envelope.md ("_cdc_extracted_at" is
  `timestamp(6) with time zone`).

  Databricks-only project as of the local-kind-stack retirement (this macro
  used to `adapter.dispatch` between Trino's `timestamp(6) with time zone`
  and Databricks' plain `timestamp` -- see git history if a non-Databricks
  target is ever reintroduced). Databricks SQL's plain `timestamp` IS an
  instant type already (stored UTC-normalized, rendered in the session time
  zone on read -- there is no separate "with time zone" qualifier because
  every TIMESTAMP behaves that way; the naive "timestamp without time zone"
  equivalent is Databricks' distinct `TIMESTAMP_NTZ` type, deliberately not
  used here). Confirmed via live cast + read-back during the Azure build
  (docs/validation/VALIDATION-databricks.md).

  Kept as a named macro (not inlined at every call site) purely so every
  `cast(x as {{ timestamp_tz_type() }})` call site across staging/marts
  models stays unchanged if this type ever needs to change again.
#}

{% macro timestamp_tz_type() -%}
    timestamp
{%- endmacro %}
