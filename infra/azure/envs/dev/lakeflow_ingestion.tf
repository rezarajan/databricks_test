# RETIRED 2026-08-06 — replaced by Lakebase Change Data Feed (lakebase.tf).
# The GA Lakeflow Connect QUERY-BASED Postgres connector (connection + serverless pipeline + scheduled job) previously ingested sis.* from the Azure Postgres Flexible Server;
# the SIS system-of-record now lives in the Lakebase Autoscaling project
# edu-sis-dev whose built-in CDF lands changes in lakehouse.bronze_lb
# (lb_<table>_history). dbt consumes them via bronze_source() mode
# `lakebase_cdf` (transform/dbt/macros/bronze_source.sql).
# The resources formerly declared here were destroyed by this removal.
# Git history (pre-2026-08-06) has the full prior contents.
