from __future__ import annotations

import json
import shutil
from pathlib import Path
from unittest.mock import MagicMock

import pytest

from edu_quality import databricks_loader
from edu_quality.config import DatabricksConfig
from edu_quality.runner import parse_artifacts, run_load

FIXTURES = Path(__file__).parent / "fixtures"


class TestParseArtifacts:
    def test_parses_full_fixture_set(self):
        check_rows, freshness_rows, summary = parse_artifacts(FIXTURES)
        assert len(check_rows) == 8
        assert len(freshness_rows) == 2
        assert summary.invocation_id == "test-invocation-0001"
        assert summary.total == 8

    def test_missing_manifest_raises(self, tmp_path):
        (tmp_path / "run_results.json").write_text("{}")
        with pytest.raises(FileNotFoundError, match="manifest.json"):
            parse_artifacts(tmp_path)

    def test_missing_run_results_raises(self, tmp_path):
        (tmp_path / "manifest.json").write_text("{}")
        with pytest.raises(FileNotFoundError, match="run_results.json"):
            parse_artifacts(tmp_path)

    def test_missing_sources_json_is_optional(self, tmp_path):
        (tmp_path / "manifest.json").write_text((FIXTURES / "manifest.json").read_text())
        (tmp_path / "run_results.json").write_text((FIXTURES / "run_results.json").read_text())
        check_rows, freshness_rows, summary = parse_artifacts(tmp_path)
        assert len(check_rows) == 8
        assert freshness_rows == []
        assert summary.total == 8


class _FakeConnection:
    """Stand-in for a DB-API connection: run_load() only calls .cursor() and
    .close() on it, never touches SQL directly (that's the loader module's
    job, which is mocked out below)."""

    def __init__(self) -> None:
        self._cursor = MagicMock()

    def cursor(self):
        return self._cursor

    def close(self) -> None:
        pass


class TestRunLoadIdempotencyKeys:
    """`sources.json` (from `dbt source freshness`) and `run_results.json`
    (from `dbt build`/`dbt test`) are two independent dbt invocations with
    their own invocation_id -- a real run virtually never has them match. A
    prior version of run_load() deleted `dq.asset_freshness` by
    run_results.json's invocation_id while the inserted rows carried
    sources.json's invocation_id, so the DELETE never matched and every
    re-run appended duplicate freshness rows instead of replacing them
    (caught live against Databricks: 3 rows -> 6 on a second identical run).
    This locks in the fix: each table's replace_invocation() must be keyed by
    the invocation_id that its own rows actually carry.
    """

    def test_freshness_delete_keyed_by_sources_json_invocation_id(self, tmp_path, monkeypatch):
        shutil.copy(FIXTURES / "manifest.json", tmp_path / "manifest.json")
        shutil.copy(FIXTURES / "run_results.json", tmp_path / "run_results.json")
        sources = json.loads((FIXTURES / "sources.json").read_text())
        sources["metadata"]["invocation_id"] = "sources-invocation-XYZ"
        (tmp_path / "sources.json").write_text(json.dumps(sources))

        fake_conn = _FakeConnection()
        calls: list[tuple[str, str]] = []

        def fake_replace_invocation(cur, config, table, invocation_id, rows):
            calls.append((table, invocation_id))

        monkeypatch.setattr(databricks_loader, "connect", lambda config: fake_conn)
        monkeypatch.setattr(databricks_loader, "ensure_schema", lambda cur, config: None)
        monkeypatch.setattr(databricks_loader, "ensure_tables", lambda cur, config: None)
        monkeypatch.setattr(databricks_loader, "replace_invocation", fake_replace_invocation)

        config = DatabricksConfig(
            host="x", http_path="/sql/1.0/warehouses/x", token="t", catalog="lakehouse"
        )
        run_load(tmp_path, config)

        calls_by_table = dict(calls)
        # run_results.json's own invocation_id (its rows' actual key).
        assert calls_by_table["check_results"] == "test-invocation-0001"
        assert calls_by_table["run_summary"] == "test-invocation-0001"
        # sources.json's own (different) invocation_id -- NOT run_results.json's.
        assert calls_by_table["asset_freshness"] == "sources-invocation-XYZ"

    def test_freshness_delete_falls_back_to_summary_id_when_no_freshness_rows(
        self, tmp_path, monkeypatch
    ):
        shutil.copy(FIXTURES / "manifest.json", tmp_path / "manifest.json")
        shutil.copy(FIXTURES / "run_results.json", tmp_path / "run_results.json")
        sources = json.loads((FIXTURES / "sources.json").read_text())
        sources["metadata"]["invocation_id"] = "sources-invocation-XYZ"
        sources["results"] = []
        (tmp_path / "sources.json").write_text(json.dumps(sources))

        fake_conn = _FakeConnection()
        calls: list[tuple[str, str]] = []

        def fake_replace_invocation(cur, config, table, invocation_id, rows):
            calls.append((table, invocation_id))

        monkeypatch.setattr(databricks_loader, "connect", lambda config: fake_conn)
        monkeypatch.setattr(databricks_loader, "ensure_schema", lambda cur, config: None)
        monkeypatch.setattr(databricks_loader, "ensure_tables", lambda cur, config: None)
        monkeypatch.setattr(databricks_loader, "replace_invocation", fake_replace_invocation)

        config = DatabricksConfig(
            host="x", http_path="/sql/1.0/warehouses/x", token="t", catalog="lakehouse"
        )
        run_load(tmp_path, config)

        calls_by_table = dict(calls)
        assert calls_by_table["asset_freshness"] == "test-invocation-0001"
