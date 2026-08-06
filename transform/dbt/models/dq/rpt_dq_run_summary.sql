-- Lightdash-only pass-through view over the loader-owned dq.run_summary
-- source. See rpt_dq_check_results.sql for the full rationale.

{{ config(materialized='view') }}

select * from {{ source('quality', 'run_summary') }}
