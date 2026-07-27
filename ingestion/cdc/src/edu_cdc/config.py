"""Environment-driven configuration, per platform/contracts/platform-contract.md.

No credentials are hard-coded beyond the documented local-dev defaults (which
match `docker run ... postgres:16` / the kind stack's Secrets); production
values are always supplied via environment variables.
"""

from __future__ import annotations

import os
from dataclasses import dataclass


def _env(name: str, default: str) -> str:
    return os.environ.get(name, default)


def _env_bool(name: str, default: bool) -> bool:
    raw = os.environ.get(name)
    if raw is None:
        return default
    return raw.strip().lower() in ("1", "true", "yes", "on")


@dataclass(frozen=True)
class PostgresConfig:
    host: str
    port: int
    user: str
    password: str
    database: str

    @property
    def dsn(self) -> str:
        return (
            f"host={self.host} port={self.port} user={self.user} "
            f"password={self.password} dbname={self.database}"
        )


@dataclass(frozen=True)
class IcebergConfig:
    rest_uri: str
    warehouse: str
    s3_endpoint: str
    s3_access_key: str
    s3_secret_key: str
    s3_region: str
    s3_path_style: bool

    def catalog_properties(self) -> dict[str, str]:
        return {
            "uri": self.rest_uri,
            "warehouse": self.warehouse,
            "s3.endpoint": self.s3_endpoint,
            "s3.access-key-id": self.s3_access_key,
            "s3.secret-access-key": self.s3_secret_key,
            "s3.region": self.s3_region,
            "s3.path-style-access": "true" if self.s3_path_style else "false",
        }


@dataclass(frozen=True)
class Settings:
    postgres: PostgresConfig
    iceberg: IcebergConfig


def load_settings() -> Settings:
    postgres = PostgresConfig(
        host=_env("SIS_PG_HOST", "localhost"),
        port=int(_env("SIS_PG_PORT", "5433")),
        user=_env("SIS_PG_USER", "sis"),
        password=_env("SIS_PG_PASSWORD", "sis_dev_password"),
        database=_env("SIS_PG_DATABASE", "sis"),
    )
    iceberg = IcebergConfig(
        rest_uri=_env("ICEBERG_REST_URI", "http://localhost:8181/catalog"),
        warehouse=_env("ICEBERG_WAREHOUSE", "lakehouse"),
        s3_endpoint=_env("S3_ENDPOINT", "http://localhost:9000"),
        s3_access_key=_env("S3_ACCESS_KEY", "minio"),
        s3_secret_key=_env("S3_SECRET_KEY", "minio_dev_password"),
        s3_region=_env("S3_REGION", "local"),
        s3_path_style=_env_bool("S3_PATH_STYLE", True),
    )
    return Settings(postgres=postgres, iceberg=iceberg)
