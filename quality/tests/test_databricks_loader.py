"""Unit tests for databricks_loader.py against a mocked databricks-sql-connector
cursor -- no live warehouse. Mirrors what a trino_loader test would look like
(mock the connector, assert the SQL/params issued), adapted for
databricks-sql-connector's `named` (`:col`) paramstyle rather than Trino's
positional `?`.
"""

from __future__ import annotations

from dataclasses import dataclass
from unittest.mock import MagicMock, call

import pytest

from edu_quality.config import DatabricksConfig
from edu_quality.databricks_loader import ensure_schema, ensure_tables, replace_invocation


@dataclass(frozen=True)
class _FakeRow:
    invocation_id: str
    node_id: str
    status: str


@pytest.fixture
def config() -> DatabricksConfig:
    return DatabricksConfig(
        host="adb-123.azuredatabricks.net",
        http_path="/sql/1.0/warehouses/abc123",
        token="fake-token",
        catalog="lakehouse",
    )


@pytest.fixture
def cur() -> MagicMock:
    cursor = MagicMock()
    cursor.fetchall.return_value = []
    return cursor


class TestEnsureSchema:
    def test_issues_create_schema(self, cur, config):
        ensure_schema(cur, config)
        cur.execute.assert_called_once_with("CREATE SCHEMA IF NOT EXISTS lakehouse.dq")
        cur.fetchall.assert_called_once()


class TestEnsureTables:
    def test_creates_all_three_tables_with_string_not_varchar(self, cur, config):
        ensure_tables(cur, config)
        assert cur.execute.call_count == 3
        statements = [c.args[0] for c in cur.execute.call_args_list]
        joined = "\n".join(statements)
        assert "varchar" not in joined
        assert "string" in joined
        assert "lakehouse.dq.check_results" in joined
        assert "lakehouse.dq.asset_freshness" in joined
        assert "lakehouse.dq.run_summary" in joined
        # Databricks rejects bare varchar (DATATYPE_MISSING_SIZE); bigint/double unchanged.
        assert "bigint" in joined
        assert "double" in joined

    def test_uses_managed_delta_tables(self, cur, config):
        ensure_tables(cur, config)
        statements = [c.args[0] for c in cur.execute.call_args_list]
        assert all("USING DELTA" in s for s in statements)


class TestReplaceInvocation:
    def test_deletes_by_invocation_id_using_named_paramstyle(self, cur, config):
        replace_invocation(cur, config, "check_results", "inv-1", [])
        cur.execute.assert_called_once_with(
            "DELETE FROM lakehouse.dq.check_results WHERE invocation_id = :invocation_id",
            {"invocation_id": "inv-1"},
        )

    def test_empty_rows_skips_insert(self, cur, config):
        replace_invocation(cur, config, "check_results", "inv-1", [])
        cur.executemany.assert_not_called()

    def test_inserts_rows_with_named_placeholders_and_dict_params(self, cur, config):
        rows = [
            _FakeRow(invocation_id="inv-1", node_id="model.a", status="pass"),
            _FakeRow(invocation_id="inv-1", node_id="model.b", status="warn"),
        ]
        replace_invocation(cur, config, "check_results", "inv-1", rows)

        assert cur.execute.call_args_list[0] == call(
            "DELETE FROM lakehouse.dq.check_results WHERE invocation_id = :invocation_id",
            {"invocation_id": "inv-1"},
        )
        insert_sql, param_dicts = cur.executemany.call_args.args
        assert insert_sql == (
            "INSERT INTO lakehouse.dq.check_results (invocation_id, node_id, status) "
            "VALUES (:invocation_id, :node_id, :status)"
        )
        assert param_dicts == [
            {"invocation_id": "inv-1", "node_id": "model.a", "status": "pass"},
            {"invocation_id": "inv-1", "node_id": "model.b", "status": "warn"},
        ]

    def test_no_positional_question_mark_placeholders(self, cur, config):
        """Guards against accidentally reusing Trino's `?` paramstyle."""
        rows = [_FakeRow(invocation_id="inv-1", node_id="model.a", status="pass")]
        replace_invocation(cur, config, "check_results", "inv-1", rows)
        insert_sql, _ = cur.executemany.call_args.args
        assert "?" not in insert_sql
