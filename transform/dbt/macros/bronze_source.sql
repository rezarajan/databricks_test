{#
  Bronze-source accessor for every staging model in this project.

  HISTORY: earlier revisions of this macro dispatched on the dbt var
  `lakeflow_ingestion_mode` across THREE physically different bronze
  landing shapes -- a self-hosted CDC job ("cdc" mode, schema `bronze`), the
  GA Lakeflow Connect query-based Postgres connector ("lakeflow_query" mode,
  schema `bronze_current`), and Lakebase Change Data Feed ("lakebase_cdf"
  mode, schema `bronze_lb`). Both the self-hosted CDC job and the
  Lakeflow Connect query-based connector were DECOMMISSIONED in the Lakebase
  migration (see TASK_PROGRESS.md's "LAKEBASE MIGRATION" log entry) -- there
  is now exactly one ingestion tool (Lakebase CDF) and exactly one bronze
  shape, so those two branches are deleted rather than kept as dead code.

  The scheduled Databricks job still passes
  `--vars '{lakeflow_ingestion_mode: lakebase_cdf}'` on every run (nothing
  wired that job invocation to change), so this macro's signature
  deliberately does NOT read that var at all -- it is simply never
  referenced here, which is exactly "tolerate and ignore": dbt only errors on
  an unknown CLI flag/malformed --vars payload, never on an unused var that
  happens to be defined.

  Lakebase CDF (infra/azure/envs/dev/lakebase.tf) appends every WAL change to
  `<source_name>.lb_<table_name>_history` with five system columns
  (_pg_change_type, _pg_lsn, _pg_xid, _timestamp, _sort_by) -- true c/u/d
  semantics AND a total order (_sort_by), so the envelope mapping below is
  exact, not synthesized:
    _cdc_op            insert -> 'c', update_postimage -> 'u',
                       delete -> 'd'; update_preimage rows are FILTERED OUT
                       (they describe the old state the postimage replaces).
    _cdc_lsn           _sort_by (monotonic across all changes; strictly
                       better than the raw _pg_lsn for cdc_rank()'s ORDER BY).
    _cdc_extracted_at  _timestamp (CDF processing time).
    _cdc_source_table  '<pg_schema>.<table_name>', matching the source
                       Postgres schema.table this CDF feed replicates.
  cdc_rank()/cdc_is_current() (macros/cdc.sql) then resolve current state per
  PK exactly as platform/contracts/cdc-envelope.md specifies, INCLUDING hard
  deletes. `* except(...)` is Databricks/Spark SQL syntax -- fine, since
  Databricks is this project's only target as of the local-kind-stack
  retirement (see profiles.yml).

  Params:
    table_name   the logical source table, e.g. 'students' or 'schools' --
                 used to build the `lb_<table_name>_history` relation name
                 AND the `_cdc_source_table` value.
    source_name  the dbt source() block this table lives under. Default
                 'bronze_lb' (the sis.* domain, models/staging/sources_lakebase.yml).
                 The admissions domain passes 'bronze_adm'
                 (models/staging/sources_admissions.yml).
    pg_schema    the source Postgres schema `_cdc_source_table` should claim,
                 e.g. 'sis' (default) or 'admissions'.

  Usage (unchanged call shape for every existing sis.* staging model -- just
  drop the now-meaningless `loaded_at_column` kwarg, which only ever applied
  to the deleted "lakeflow_query" branch):

    with source as (
        {{ bronze_source('students') }}
    ),
    ranked as (
        select *, {{ cdc_rank(['student_id']) }} as _cdc_rn
        from source
    ),
    ...

  Admissions domain usage (source_name/pg_schema overridden):

    {{ bronze_source('schools', source_name='bronze_adm', pg_schema='admissions') }}
    {{ bronze_source('parent_portal', source_name='bronze_adm', pg_schema='admissions') }}
#}

{% macro bronze_source(table_name, source_name='bronze_lb', pg_schema='sis') -%}
    select
        * except (_pg_change_type, _pg_lsn, _pg_xid, _timestamp, _sort_by),
        case _pg_change_type
            when 'insert' then 'c'
            when 'update_postimage' then 'u'
            when 'delete' then 'd'
        end as _cdc_op,
        _sort_by as _cdc_lsn,
        cast(_timestamp as {{ timestamp_tz_type() }}) as _cdc_extracted_at,
        cast('{{ pg_schema }}.{{ table_name }}' as {{ dbt.type_string() }}) as _cdc_source_table
    from {{ source(source_name, 'lb_' ~ table_name ~ '_history') }}
    where _pg_change_type != 'update_preimage'
{%- endmacro %}
