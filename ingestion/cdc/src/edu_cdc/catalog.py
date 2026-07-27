"""Iceberg REST catalog (Lakekeeper) helpers."""

from __future__ import annotations

from pyiceberg.catalog import Catalog, load_catalog

from edu_cdc.config import IcebergConfig
from edu_cdc.constants import BRONZE_NAMESPACE


def get_catalog(config: IcebergConfig) -> Catalog:
    """Load the Iceberg REST catalog (Lakekeeper) per platform-contract.md."""
    return load_catalog(
        "lakehouse",
        **{"type": "rest", **config.catalog_properties()},
    )


def ensure_bronze_namespace(catalog: Catalog) -> None:
    catalog.create_namespace_if_not_exists(BRONZE_NAMESPACE)


def bronze_identifier(table: str) -> tuple[str, str]:
    return (BRONZE_NAMESPACE, table)
