-- Lightdash-only pass-through view over the loader-owned dq.asset_freshness
-- source. See rpt_dq_check_results.sql for the full rationale.

{{ config(materialized='view') }}

select * from {{ source('quality', 'asset_freshness') }}
