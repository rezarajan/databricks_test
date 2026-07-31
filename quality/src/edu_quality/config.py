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


@dataclass(frozen=True)
class DatabricksConfig:
    host: str
    http_path: str
    token: str
    catalog: str


def load_databricks_config() -> DatabricksConfig:
    """Reuses the same env vars as the dbt `databricks` target (profiles.yml)
    for consistency: `DBT_DATABRICKS_HOST` (bare host, no scheme),
    `DBT_DATABRICKS_HTTP_PATH`, `DBT_DATABRICKS_TOKEN`. Catalog defaults to
    `lakehouse`, overridable via `EDU_QUALITY_CATALOG` (dbt's own catalog
    setting lives in profiles.yml, not the environment, so it has no
    matching env var to reuse)."""
    host = os.environ.get("DBT_DATABRICKS_HOST")
    http_path = os.environ.get("DBT_DATABRICKS_HTTP_PATH")
    token = os.environ.get("DBT_DATABRICKS_TOKEN")
    missing = [
        name
        for name, value in (
            ("DBT_DATABRICKS_HOST", host),
            ("DBT_DATABRICKS_HTTP_PATH", http_path),
            ("DBT_DATABRICKS_TOKEN", token),
        )
        if not value
    ]
    if missing:
        raise OSError(
            "Missing required environment variable(s) for EDU_QUALITY_ENGINE=databricks: "
            + ", ".join(missing)
        )
    return DatabricksConfig(
        host=host,  # type: ignore[arg-type]  -- narrowed by the `missing` check above
        http_path=http_path,  # type: ignore[arg-type]
        token=token,  # type: ignore[arg-type]
        catalog=_env("EDU_QUALITY_CATALOG", "lakehouse"),
    )


def load_engine_name() -> str:
    """Which loader backend to use, from `EDU_QUALITY_ENGINE` (default
    `trino`, matching the local-stack default so the local path is
    unaffected unless this is explicitly set)."""
    engine = _env("EDU_QUALITY_ENGINE", "trino").strip().lower()
    if engine not in ("trino", "databricks"):
        raise ValueError(
            f"Unsupported EDU_QUALITY_ENGINE={engine!r}; expected 'trino' or 'databricks'"
        )
    return engine
