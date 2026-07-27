# Superset image with the Trino SQLAlchemy dialect + Postgres driver baked in,
# so no extra pip install is needed at runtime. Built by scripts/local-up.sh
# and loaded into the kind cluster (never pushed to a registry).
FROM apache/superset:4.1.2

USER root
RUN pip install --no-cache-dir \
        "trino[sqlalchemy]==0.338.0" \
        "psycopg2-binary==2.9.12"
USER superset
