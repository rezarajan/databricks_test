"""Environment-driven configuration, per platform/contracts/platform-contract.md.

No credentials are hard-coded beyond the documented local-dev defaults (Trino
on the local kind stack has no auth); production values are always supplied
via environment variables.
"""

from __future__ import annotations

import os
from dataclasses import dataclass


def _env(name: str, default: str) -> str:
    return os.environ.get(name, default)


@dataclass(frozen=True)
class TrinoConfig:
    host: str
    port: int
    user: str
    catalog: str


def load_trino_config() -> TrinoConfig:
    return TrinoConfig(
        host=_env("TRINO_HOST", "localhost"),
        port=int(_env("TRINO_PORT", "8080")),
        user=_env("TRINO_USER", "dbt"),
        catalog=_env("TRINO_CATALOG", "lakehouse"),
    )
