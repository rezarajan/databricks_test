{#
  Ingestion-mode dispatch for bronze staging sources.

  Stream A (feat/ingestion-lakeflow-query) replaces the always-on self-hosted
  edu-cdc job with the GA Lakeflow Connect QUERY-BASED Postgres connector
  (infra/azure/envs/dev/lakeflow_ingestion.tf). The two ingestion tools land
  data under the SAME logical bronze layer but with DIFFERENT physical
  shapes, and this macro is the one place that reconciles them so every
  stg_sis__*.sql model -- and the cdc_rank()/cdc_is_current() resolution
  logic in macros/cdc.sql -- is UNCHANGED regardless of which tool landed the
  data. That is exactly the substitution-boundary guarantee
  platform/contracts/platform-contract.md requires ("swapping the ingestion
  tool must not change any dbt model").

  Mode "cdc" (default, dbt var `lakeflow_ingestion_mode`):
    The self-hosted edu-cdc job (or an unpaused fallback run of it) appends
    full r/c/u/d envelope rows to `bronze.<table>`, exactly per
    platform/contracts/cdc-envelope.md. `bronze_source()` is a passthrough to
    `source('bronze', table_name)` in this mode -- byte-identical to every
    staging model's SQL before Stream A.

  Mode "lakeflow_query" (dbt var `lakeflow_ingestion_mode: lakeflow_query`):
    The Lakeflow Connect query-based connector upserts CURRENT-ROW STATE (one
    row per primary key, SCD_TYPE_1, no delete tombstones, no per-change
    history) into `bronze_current.<table>`. Those native destination tables
    hold ONLY the source columns -- no `_cdc_*` envelope at all, because the
    concept doesn't apply: query-based ingestion never sees discrete
    insert/update/delete events, only "the latest state as of this run".

    `bronze_source()` synthesizes the 4 envelope columns on top of
    `bronze_current.<table>` so downstream SQL is identical either way:
      _cdc_op            constant 'r' -- there is no c/u/d distinction to
                          report; every row is "the current state we most
                          recently read".
      _cdc_lsn            constant 0 -- no LSN/position concept for
                          query-based ingestion.
      _cdc_extracted_at   the table's own cursor-column value (`updated_at` /
                          `injected_at`), cast to a timestamp, or
                          current_timestamp() for tables ingested with no
                          cursor column at all (school_district_map -- see
                          lakeflow_ingestion.tf's header comment; it is
                          full-refreshed every pipeline run instead). This is
                          an APPROXIMATION of capture time, not a true
                          extraction timestamp -- it exists only so
                          cdc_rank()'s ORDER BY has something to sort by.
      _cdc_source_table   'sis.<table_name>', the same convention the CDC
                          path uses.

    Because `bronze_current` already holds exactly one row per primary key
    (the pipeline's own MERGE), cdc_rank()/cdc_is_current() are a no-op here
    (rank is trivially 1, op is never 'd') -- they stay in every staging
    model's SQL only so the two paths remain byte-for-byte interchangeable.

  ACCEPTED TRADE-OFF (documented per docs/lakeflow-query-ingestion-runbook.md):
  hard deletes and intermediate row states between scheduled pipeline runs are
  NOT recoverable under "lakeflow_query" mode -- only the latest state per PK
  survives. Injected DQ defects (duplicate surrogate-key rows, NULL
  identifiers, invalid status codes, orphaned FKs, late-arriving records) are
  UNAFFECTED: they are still copied verbatim into bronze_current (never
  "fixed"), because the connector merges by the SURROGATE primary key, not
  the natural key the defects duplicate.

  Usage (replaces the old literal `select * from {{ source('bronze', 'X') }}`
  in each staging model's `source` CTE):

    with source as (
        {{ bronze_source('students', loaded_at_column='updated_at') }}
    ),
    ranked as (
        select *, {{ cdc_rank(['student_id']) }} as _cdc_rn
        from source
    ),
    ...
#}

{#
  Mode "lakebase_cdf" (dbt var `lakeflow_ingestion_mode: lakebase_cdf`):
    Lakebase Change Data Feed (infra/azure/envs/dev/lakebase.tf) appends every
    WAL change to `bronze_lb.lb_<table>_history` with five system columns
    (_pg_change_type, _pg_lsn, _pg_xid, _timestamp, _sort_by). This is the
    RICHEST of the three paths -- true c/u/d semantics AND a total order
    (_sort_by) -- so the envelope mapping is exact, not synthesized:
      _cdc_op            insert -> 'c', update_postimage -> 'u',
                         delete -> 'd'; update_preimage rows are FILTERED OUT
                         (they describe the old state the postimage replaces).
      _cdc_lsn           _sort_by (monotonic across all changes; strictly
                         better than the raw _pg_lsn for cdc_rank()'s ORDER BY).
      _cdc_extracted_at  _timestamp (CDF processing time).
      _cdc_source_table  'sis.<table>', same convention as the other modes.
    cdc_rank()/cdc_is_current() then resolve current state per PK exactly as
    the contract specifies, INCLUDING hard deletes (unlike lakeflow_query).
    NOTE: uses Databricks `* except(...)` -- this mode is Databricks-only by
    definition (local kind keeps mode "cdc").
#}

{% macro bronze_source(table_name, loaded_at_column=none) -%}
{%- if var('lakeflow_ingestion_mode', 'cdc') == 'lakebase_cdf' -%}
    select
        * except (_pg_change_type, _pg_lsn, _pg_xid, _timestamp, _sort_by),
        case _pg_change_type
            when 'insert' then 'c'
            when 'update_postimage' then 'u'
            when 'delete' then 'd'
        end as _cdc_op,
        _sort_by as _cdc_lsn,
        cast(_timestamp as {{ timestamp_tz_type() }}) as _cdc_extracted_at,
        cast('sis.{{ table_name }}' as {{ dbt.type_string() }}) as _cdc_source_table
    from {{ source('bronze_lb', 'lb_' ~ table_name ~ '_history') }}
    where _pg_change_type != 'update_preimage'
{%- elif var('lakeflow_ingestion_mode', 'cdc') == 'lakeflow_query' -%}
    select
        *,
        'r' as _cdc_op,
        cast(0 as bigint) as _cdc_lsn,
        cast(
            {{ loaded_at_column if loaded_at_column else 'current_timestamp()' }}
            as {{ timestamp_tz_type() }}
        ) as _cdc_extracted_at,
        cast('sis.{{ table_name }}' as {{ dbt.type_string() }}) as _cdc_source_table
    from {{ source('bronze_current', table_name) }}
{%- else -%}
    select * from {{ source('bronze', table_name) }}
{%- endif -%}
{%- endmacro %}
