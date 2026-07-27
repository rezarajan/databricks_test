# debezium/postgres:16 ships Debezium's own `decoderbufs` output plugin and
# `test_decoding`, but NOT wal2json (verified by inspecting
# /usr/lib/postgresql/16/lib inside the image). Our CDC design
# (platform/contracts, ADRs) uses wal2json, so we add it from the same PGDG
# apt repo the base image already trusts. Built and loaded into kind by
# scripts/local-up.sh, never pushed.
FROM debezium/postgres:16

RUN apt-get update \
    && apt-get install -y --no-install-recommends postgresql-16-wal2json \
    && rm -rf /var/lib/apt/lists/*
