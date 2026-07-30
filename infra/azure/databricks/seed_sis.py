# Databricks notebook source
# Seed the Azure SIS Postgres (source OLTP) with deterministic demo data, then
# set up logical-replication CDC (publication + slot) for Lakeflow Connect.
# Runs in-workspace on a classic VNet-injected cluster so it reaches the PRIVATE
# Postgres via the private endpoint. datagen is installed straight from the public
# repo; PG credentials arrive as job parameters.

# COMMAND ----------
# MAGIC %pip install "git+https://github.com/rezarajan/databricks_test.git#subdirectory=datagen" psycopg2-binary

# COMMAND ----------
dbutils.library.restartPython()

# COMMAND ----------
import os
import subprocess

pg_host = dbutils.widgets.get("pg_host")
pg_user = dbutils.widgets.get("pg_user")
pg_password = dbutils.widgets.get("pg_password")
pg_database = dbutils.widgets.get("pg_database")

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
result = subprocess.run(["edu-datagen", "seed"], env=env, capture_output=True, text=True)
print(result.stdout)
print(result.stderr)
if result.returncode != 0:
    raise RuntimeError(f"edu-datagen seed failed (exit {result.returncode})")

# COMMAND ----------
# Logical-replication CDC setup for Lakeflow Connect (publication + slot).
import psycopg2

conn = psycopg2.connect(
    host=pg_host, port=5432, user=pg_user, password=pg_password,
    dbname=pg_database, sslmode="require",
)
conn.autocommit = True
cur = conn.cursor()

# Full row images so updates/deletes replicate cleanly.
cur.execute("SELECT tablename FROM pg_tables WHERE schemaname = 'sis'")
for (tbl,) in cur.fetchall():
    cur.execute(f'ALTER TABLE sis."{tbl}" REPLICA IDENTITY FULL')

cur.execute("DROP PUBLICATION IF EXISTS databricks_publication")
cur.execute("CREATE PUBLICATION databricks_publication FOR TABLES IN SCHEMA sis")

cur.execute("SELECT 1 FROM pg_replication_slots WHERE slot_name = 'databricks_slot'")
if cur.fetchone() is None:
    cur.execute("SELECT pg_create_logical_replication_slot('databricks_slot', 'pgoutput')")

cur.close()
conn.close()
print("CDC ready: publication 'databricks_publication' + slot 'databricks_slot' on schema sis")
