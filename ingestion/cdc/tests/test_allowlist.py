"""Verify edu_cdc.constants.TABLE_ALLOWLIST / TABLE_PRIMARY_KEYS stay in sync
with the canonical DDL in platform/contracts/source-schema.sql (parsed
directly, not imported, so this test fails loudly on contract drift).
"""

from __future__ import annotations

import re
from pathlib import Path

from edu_cdc.constants import SIS_SCHEMA, TABLE_ALLOWLIST, TABLE_PRIMARY_KEYS

REPO_ROOT = Path(__file__).parents[3]
SOURCE_SCHEMA_SQL = REPO_ROOT / "platform" / "contracts" / "source-schema.sql"

_CREATE_TABLE_RE = re.compile(r"CREATE TABLE\s+sis\.(\w+)\s*\(", re.IGNORECASE)
_INLINE_PK_RE = re.compile(r"(\w+)\s+[\w()]+(?:\s+\w+)*\s+PRIMARY KEY\b", re.IGNORECASE)
_TABLE_PK_RE = re.compile(r"PRIMARY KEY\s*\(([^)]+)\)", re.IGNORECASE)


def _parse_ddl_tables() -> dict[str, tuple[str, ...]]:
    """Parse `CREATE TABLE sis.<name> (...)` blocks and their primary keys."""
    sql = SOURCE_SCHEMA_SQL.read_text()

    tables: dict[str, tuple[str, ...]] = {}
    for match in _CREATE_TABLE_RE.finditer(sql):
        table_name = match.group(1)
        # Grab the statement body up to the matching closing `);`.
        start = match.end()
        end = sql.index(");", start)
        body = sql[start:end]

        table_pk_match = _TABLE_PK_RE.search(body)
        if table_pk_match:
            pk_cols = tuple(c.strip() for c in table_pk_match.group(1).split(","))
        else:
            inline_match = _INLINE_PK_RE.search(body)
            pk_cols = (inline_match.group(1),) if inline_match else ()

        tables[table_name] = pk_cols
    return tables


def test_source_schema_sql_is_readable():
    assert SOURCE_SCHEMA_SQL.is_file(), f"expected contract file at {SOURCE_SCHEMA_SQL}"


def test_ddl_declares_sis_schema():
    sql = SOURCE_SCHEMA_SQL.read_text()
    assert f"CREATE SCHEMA IF NOT EXISTS {SIS_SCHEMA}" in sql


def test_allowlist_matches_ddl_table_set():
    ddl_tables = _parse_ddl_tables()
    assert set(TABLE_ALLOWLIST) == set(ddl_tables), (
        f"allowlist/DDL mismatch: only in allowlist={set(TABLE_ALLOWLIST) - set(ddl_tables)}, "
        f"only in DDL={set(ddl_tables) - set(TABLE_ALLOWLIST)}"
    )
    # All 11 sis.* tables from the contract DDL (incl. interventions and
    # dq_injected_defects).
    assert len(TABLE_ALLOWLIST) == 11


def test_allowlist_includes_school_district_map():
    # Deliberately unenforced-FK DQ table; must be captured by CDC like any
    # other sis.* table (see cdc-envelope.md rule 1: source fidelity).
    assert "school_district_map" in TABLE_ALLOWLIST


def test_primary_keys_match_ddl():
    ddl_tables = _parse_ddl_tables()
    for table, pk_cols in TABLE_PRIMARY_KEYS.items():
        assert table in ddl_tables, f"{table} missing from DDL"
        assert pk_cols == ddl_tables[table], (
            f"{table}: constants declares PK {pk_cols}, DDL declares {ddl_tables[table]}"
        )
