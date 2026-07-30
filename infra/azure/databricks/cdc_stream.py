# Databricks notebook source
# Run edu-cdc as a CONTINUOUS Databricks job: Postgres wal2json logical
# replication -> Delta bronze tables in Unity Catalog. This replaces Lakeflow
# Connect's Postgres CDC connector (preview-gated at the time of writing) with
# our own proven wal2json-based engine (the same one used against the local
# Iceberg/Lakekeeper stack), redirected through a `SparkDeltaSink` instead of
# the Iceberg sink. Runs in-workspace on a classic VNet-injected cluster so it
# reaches the PRIVATE Azure Postgres Flexible Server via the private endpoint.
# The PG password is read from a KV-backed Databricks secret scope
# (dbutils.secrets); only non-secret pointers are widget params.
#
# edu_cdc ships no runtime dependency on repo-root files (its DDL/PK map is
# hardcoded Python literals in constants.py; the only `parents[N]`/DDL-parsing
# reference in the whole package lives in tests/test_allowlist.py, which is
# test code, not shipped package code, and this notebook does not run the
# test suite). So, unlike seed_sis.py's full-repo editable install (required
# because edu_datagen resolves platform/contracts/source-schema.sql relative
# to its own file at runtime), an editable install of just the ingestion/cdc
# subdirectory is sufficient here.
#
# This notebook is the continuous job body: `run_stream(..., once=False)`
# blocks forever, so the job is expected to run as an always-on / continuous
# Databricks Job, not a scheduled batch trigger.

# COMMAND ----------
# MAGIC %sh
# MAGIC rm -rf /tmp/edurepo && git clone --depth 1 https://github.com/rezarajan/databricks_test.git /tmp/edurepo

# COMMAND ----------
# MAGIC %pip install -e /tmp/edurepo/ingestion/cdc

# COMMAND ----------
dbutils.library.restartPython()

# COMMAND ----------
import os

pg_host = dbutils.widgets.get("pg_host")
pg_user = dbutils.widgets.get("pg_user")
pg_database = dbutils.widgets.get("pg_database")
# Password comes from the KV-backed secret scope, never a plaintext parameter.
# dbutils.secrets.get returns a redacted value (masked in output/logs).
pg_password = dbutils.secrets.get(
    scope=dbutils.widgets.get("pg_secret_scope"),
    key=dbutils.widgets.get("pg_secret_key"),
)

# edu-cdc runs in-process in this notebook (not via subprocess, unlike
# seed_sis.py's `edu-datagen` invocation), so `edu_cdc.config.load_settings()`
# reads these directly from `os.environ` -- they must be set there, not just
# passed as a subprocess `env=` mapping.
os.environ["SIS_PG_HOST"] = pg_host
os.environ["SIS_PG_PORT"] = "5432"
os.environ["SIS_PG_USER"] = pg_user
os.environ["SIS_PG_PASSWORD"] = pg_password
os.environ["SIS_PG_DATABASE"] = pg_database
os.environ["PGSSLMODE"] = "require"

# COMMAND ----------
# Snapshot (idempotent: creates the wal2json 'edu_cdc' replication slot if
# missing, skips any table that already has snapshot rows unless --force is
# threaded through here) followed by the continuous stream. Both are backed
# by the same SparkDeltaSink, writing bronze Delta tables into
# lakehouse.bronze.<table> via Unity Catalog instead of Iceberg/Lakekeeper.
from edu_cdc.config import load_settings
from edu_cdc.sink_delta import SparkDeltaSink
from edu_cdc.snapshot import run_snapshot
from edu_cdc.stream import run_stream

settings = load_settings()
sink = SparkDeltaSink(spark, catalog="lakehouse", schema="bronze")  # noqa: F821 (Databricks-injected)

run_snapshot(settings, sink=sink)

# COMMAND ----------
# Blocks forever -- this is the continuous job body. once=False means it never
# returns; the job stays "RUNNING" and Databricks restarts it per the job's
# retry policy if it ever exits/crashes.
run_stream(settings, sink=sink, once=False)
