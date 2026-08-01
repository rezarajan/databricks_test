"""Contract-linked constants for the CDC ingestion service.

The table allowlist and primary-key map below are the ingestion-side mirror
of ``platform/contracts/source-schema.sql`` (the canonical DDL) and
``platform/contracts/cdc-envelope.md`` (the envelope shape). Any change to
the source schema's table set or primary keys MUST be reflected here; the
``tests/test_allowlist.py`` suite parses the DDL file directly to catch
drift between this module and the contract.
"""

from __future__ import annotations

SIS_SCHEMA = "sis"

BRONZE_NAMESPACE = "bronze"

# Table name -> tuple of primary-key column names, in the order declared by
# `PRIMARY KEY (...)` in source-schema.sql. Order matters for
# `school_district_map`, whose key is composite.
#
TABLE_PRIMARY_KEYS: dict[str, tuple[str, ...]] = {
    "districts": ("district_id",),
    "schools": ("school_id",),
    "school_district_map": ("school_id", "valid_from"),
    "interventions": ("intervention_id",),
    "students": ("student_id",),
    "classes": ("class_id",),
    "enrollments": ("enrollment_id",),
    "attendance_events": ("attendance_id",),
    "assessments": ("assessment_id",),
    "assessment_results": ("result_id",),
    "dq_injected_defects": ("defect_id",),
}

# The sis.* tables that ingestion must land as bronze.<table>, in
# source-schema.sql declaration order.
TABLE_ALLOWLIST: tuple[str, ...] = tuple(TABLE_PRIMARY_KEYS.keys())

# CDC envelope columns, per platform/contracts/cdc-envelope.md.
ENVELOPE_COLUMNS: tuple[str, ...] = (
    "_cdc_op",
    "_cdc_lsn",
    "_cdc_extracted_at",
    "_cdc_source_table",
)

REPLICATION_SLOT_NAME = "edu_cdc"
WAL2JSON_PLUGIN = "wal2json"


def source_table_name(table: str) -> str:
    """Return the `sis.<table>` value used for `_cdc_source_table`."""
    return f"{SIS_SCHEMA}.{table}"


def bronze_table_name(table: str) -> str:
    """Return the `bronze.<table>` Iceberg identifier."""
    return f"{BRONZE_NAMESPACE}.{table}"
