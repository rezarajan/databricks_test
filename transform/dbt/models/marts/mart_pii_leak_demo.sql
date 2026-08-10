{{ config(enabled = var('enable_pii_leak_demo', false), materialized='table') }}

{#
  DELIBERATE "new job forgot to strip PII" simulation -- disabled by default
  (`enable_pii_leak_demo` defaults false, so this model is never built by a
  normal `dbt build`/`dbt parse` and cannot regress the real gold layer).

  Selects date_of_birth straight out of stg_adm__children into a gold table
  -- exactly the mistake macros/pii_guard.sql exists to catch. Run:

    dbt build --select mart_pii_leak_demo --vars '{enable_pii_leak_demo: true}'

  against a Databricks target: the model builds successfully (dbt has no
  way to know this is wrong at build time -- that's the point), then
  on-run-end's assert_no_pii_leaks() queries
  `{{ target.catalog }}.information_schema.columns` for schema in
  ('gold','pub') and finds `gold.mart_pii_leak_demo.date_of_birth`, which
  matches seeds/pii_registry.csv by column name and fails the whole
  `dbt build` with a compiler error naming the offending schema.table.column.
#}

select
    child_id,
    date_of_birth
from {{ ref('stg_adm__children') }}
