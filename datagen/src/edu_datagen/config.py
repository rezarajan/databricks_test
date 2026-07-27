"""Connection configuration, read from environment variables.

Defaults match `platform/contracts/platform-contract.md` (local kind stack
Postgres source, NodePort/port-forward on localhost:5433). No credentials are
hard-coded beyond these documented local-dev defaults.
"""

from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class PgConfig:
    host: str
    port: int
    user: str
    password: str
    dbname: str

    @property
    def dsn(self) -> str:
        return (
            f"host={self.host} port={self.port} user={self.user} "
            f"password={self.password} dbname={self.dbname}"
        )


def load_pg_config() -> PgConfig:
    return PgConfig(
        host=os.environ.get("SIS_PG_HOST", "localhost"),
        port=int(os.environ.get("SIS_PG_PORT", "5433")),
        user=os.environ.get("SIS_PG_USER", "sis"),
        password=os.environ.get("SIS_PG_PASSWORD", "sis_dev_password"),
        dbname=os.environ.get("SIS_PG_DATABASE", "sis"),
    )
