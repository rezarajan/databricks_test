# Superset image with the Trino SQLAlchemy dialect + Postgres driver baked in,
# so no extra pip install is needed at runtime. Built by scripts/local-up.sh
# and loaded into the kind cluster (never pushed to a registry).
FROM apache/superset:4.1.2

USER root
RUN pip install --no-cache-dir \
        "trino[sqlalchemy]==0.338.0" \
        "psycopg2-binary==2.9.12"

# Bake an env-driven superset_config.py so the image is self-configuring on
# Azure Container Apps (which can't mount a ConfigMap). The local k8s stack
# mounts its own superset_config.py over this path, so local behavior is
# unchanged; on Azure this file wires SQLALCHEMY_DATABASE_URI (Postgres) etc.
COPY superset_config.py /app/pythonpath/superset_config.py

USER superset
