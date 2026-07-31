# Superset image with the Trino SQLAlchemy dialect + Postgres driver baked in,
# so no extra pip install is needed at runtime. Built by scripts/local-up.sh
# and loaded into the kind cluster (never pushed to a registry). The SAME
# image is also pushed to ACR and run as the Azure Container App (see
# docs/azure-deploy-unblock.md) -- the Databricks dialect below is only
# exercised there (reporting/superset/assets/databases/lakehouse.databricks.yaml),
# harmless to bake in for local kind too.
FROM apache/superset:4.1.2

USER root
RUN pip install --no-cache-dir \
        "trino[sqlalchemy]==0.338.0" \
        "psycopg2-binary==2.9.12" \
        "databricks-sql-connector==4.4.0" \
        "databricks-sqlalchemy==1.0.5"
# databricks-sqlalchemy pinned to the 1.0.x line, NOT 2.0.x: Superset 4.1.2
# pins sqlalchemy>=1.4,<2 (requirements/base.txt: sqlalchemy==1.4.52).
# databricks-sqlalchemy 1.0.5 requires sqlalchemy>=1.3.24,<2.0.0 (compatible);
# the 2.0.x line requires sqlalchemy>=2.0.21, which would break Superset
# entirely. Do NOT swap in the older community `sqlalchemy-databricks`
# package (unmaintained since 2022, drags in PyHive) -- this is the
# Databricks Labs-maintained dialect, registers the `databricks://` URI
# scheme via its `sqlalchemy.dialects` entry point.

# Bake an env-driven superset_config.py so the image is self-configuring on
# Azure Container Apps (which can't mount a ConfigMap). The local k8s stack
# mounts its own superset_config.py over this path, so local behavior is
# unchanged; on Azure this file wires SQLALCHEMY_DATABASE_URI (Postgres) etc.
COPY superset_config.py /app/pythonpath/superset_config.py

USER superset
