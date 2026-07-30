# Databricks notebook source
# Seed the Azure SIS Postgres (source OLTP) with deterministic demo data, then
# set the source-side prerequisites for logical-decoding CDC. The edu-cdc engine
# (run by the edu-sis-cdc continuous job) creates its OWN wal2json slot at
# snapshot time, so this only needs REPLICA IDENTITY FULL + role REPLICATION.
# Runs in-workspace on a classic VNet-injected cluster so it reaches the PRIVATE
# Postgres via the private endpoint. The PG password is read from a KV-backed
# Databricks secret scope (dbutils.secrets); only non-secret pointers are params.
#
# datagen resolves its DDL (platform/contracts/source-schema.sql) relative to the
# REPO ROOT (parents[3] of its own file), so it needs a full repo checkout — an
# editable install of a clone, not a pip install of just the datagen/ subdir.

# COMMAND ----------
# MAGIC %sh
# MAGIC rm -rf /tmp/edurepo && git clone --depth 1 https://github.com/rezarajan/databricks_test.git /tmp/edurepo

# COMMAND ----------
# MAGIC %pip install -e /tmp/edurepo/datagen psycopg2-binary

# COMMAND ----------
dbutils.library.restartPython()

# COMMAND ----------
import os
import subprocess

pg_host = dbutils.widgets.get("pg_host")
pg_user = dbutils.widgets.get("pg_user")
pg_database = dbutils.widgets.get("pg_database")
# Password comes from the KV-backed secret scope, never a plaintext parameter.
# dbutils.secrets.get returns a redacted value (masked in output/logs).
pg_password = dbutils.secrets.get(
    scope=dbutils.widgets.get("pg_secret_scope"),
    key=dbutils.widgets.get("pg_secret_key"),
)

env = {
    **os.environ,
    "SIS_PG_HOST": pg_host,
    "SIS_PG_PORT": "5432",
    "SIS_PG_USER": pg_user,
    "SIS_PG_PASSWORD": pg_password,
    "SIS_PG_DATABASE": pg_database,
    "PGSSLMODE": "require",
}

# COMMAND ----------
# Generate + load the SIS data (deterministic; injects documented DQ defects).
# Editable install keeps edu_datagen's __file__ inside /tmp/edurepo, so its
# _REPO_ROOT resolves to the clone where platform/contracts/ exists.
result = subprocess.run(["edu-datagen", "seed", "--drop"], env=env, capture_output=True, text=True)
print(result.stdout)
print(result.stderr)
if result.returncode != 0:
    raise RuntimeError(
        f"edu-datagen seed failed (exit {result.returncode}):\n"
        f"STDOUT:\n{result.stdout[-2500:]}\nSTDERR:\n{result.stderr[-2500:]}"
    )

# COMMAND ----------
# Source-side CDC prerequisites for edu-cdc (wal2json logical decoding).
# edu-cdc creates its OWN wal2json slot ('edu_cdc') at snapshot time, so here we
# only set: full pre-images for updates/deletes (REPLICA IDENTITY FULL) and the
# REPLICATION attribute on the admin role (required to create slots on Azure PG
# Flexible Server). We also retire the pgoutput slot + publication left over from
# the preview-gated Lakeflow Connect attempt so an unconsumed slot doesn't pin WAL.
import psycopg2

conn = psycopg2.connect(
    host=pg_host, port=5432, user=pg_user, password=pg_password,
    dbname=pg_database, sslmode="require",
)
conn.autocommit = True
cur = conn.cursor()

cur.execute("SELECT tablename FROM pg_tables WHERE schemaname = 'sis'")
for (tbl,) in cur.fetchall():
    cur.execute(f'ALTER TABLE sis."{tbl}" REPLICA IDENTITY FULL')

cur.execute(f'ALTER ROLE "{pg_user}" WITH REPLICATION')

# Cleanup: drop the unused Lakeflow-era pgoutput slot + publication if present.
cur.execute("SELECT 1 FROM pg_replication_slots WHERE slot_name = 'databricks_slot'")
if cur.fetchone() is not None:
    cur.execute("SELECT pg_drop_replication_slot('databricks_slot')")
cur.execute("DROP PUBLICATION IF EXISTS databricks_publication")

cur.close()
conn.close()
print(
    "Source CDC prerequisites ready: REPLICA IDENTITY FULL on sis.* + role "
    "REPLICATION. edu-cdc will create its own wal2json slot 'edu_cdc'."
)
