from __future__ import annotations

import json
from pathlib import Path

import pytest

from edu_quality.artifacts import (
    ManifestIndex,
    build_run_summary,
    load_asset_freshness,
    load_check_results,
)

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture
def manifest() -> dict:
    return json.loads((FIXTURES / "manifest.json").read_text())


@pytest.fixture
def run_results() -> dict:
    return json.loads((FIXTURES / "run_results.json").read_text())


@pytest.fixture
def sources_result() -> dict:
    return json.loads((FIXTURES / "sources.json").read_text())


def _by_node_id(rows, node_id):
    for row in rows:
        if row.node_id == node_id:
            return row
    raise KeyError(node_id)


class TestLoadCheckResults:
    def test_row_count_matches_results(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        assert len(rows) == len(run_results["results"])

    def test_invocation_id_and_run_started_at_from_metadata(self, manifest, run_results):
        rows, invocation_id, run_started_at = load_check_results(manifest, run_results)
        assert invocation_id == "test-invocation-0001"
        assert run_started_at == "2026-07-27T12:00:00Z"
        assert all(r.invocation_id == invocation_id for r in rows)
        assert all(r.run_started_at == run_started_at for r in rows)

    def test_model_row_shape(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(rows, "model.education.stg_sis__students")
        assert row.node_name == "stg_sis__students"
        assert row.resource_type == "model"
        assert row.status == "success"
        assert row.test_severity is None
        assert row.owner == "data-platform"
        assert row.layer == "silver"
        assert row.model_refs == "stg_sis__students"
        assert row.column_name is None
        assert row.execution_time_s == pytest.approx(1.23)

    def test_gold_layer_and_owner(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(rows, "model.education.dim_student")
        assert row.layer == "gold"
        assert row.owner == "education-analytics"

    def test_dq_layer(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(rows, "model.education.dq_source_defect_summary")
        assert row.layer == "dq"
        assert row.status == "skipped"

    def test_single_dependency_test_row(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(rows, "test.education.unique_stg_sis__students_student_id.abc123")
        assert row.resource_type == "test"
        assert row.test_severity == "ERROR"
        assert row.status == "pass"
        assert row.failures == 0
        assert row.column_name == "student_id"
        assert row.model_refs == "stg_sis__students"
        # a generic test carries no meta of its own -- owner/layer are
        # inherited from the model it depends on.
        assert row.owner == "data-platform"
        assert row.layer == "silver"

    def test_warn_severity_test_row(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(
            rows, "test.education.not_null_stg_sis__students_student_code.def456"
        )
        assert row.test_severity == "warn"
        assert row.status == "warn"
        assert row.failures == 5

    def test_multi_dependency_test_joins_all_model_refs(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(
            rows, "test.education.relationships_fct_enrollment_student_id.ghi789"
        )
        assert row.model_refs == "dim_student,fct_enrollment"
        assert row.status == "fail"
        assert row.failures == 2

    def test_test_depending_on_source_gets_bronze_source_layer(self, manifest, run_results):
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(
            rows, "test.education.not_null_bronze_students_student_id.jkl012"
        )
        assert row.model_refs == "students"
        assert row.layer == "bronze-source"
        assert row.owner == "data-platform"

    def test_unknown_unique_id_falls_back_gracefully(self, manifest, run_results):
        run_results["results"].append(
            {
                "unique_id": "model.education.not_in_manifest",
                "status": "success",
                "execution_time": 0.05,
                "failures": None,
            }
        )
        rows, _, _ = load_check_results(manifest, run_results)
        row = _by_node_id(rows, "model.education.not_in_manifest")
        assert row.node_name == "model.education.not_in_manifest"
        assert row.resource_type == "model"
        assert row.owner is None
        assert row.layer == "unknown"


class TestLoadAssetFreshness:
    def test_row_count(self, manifest, sources_result):
        rows, invocation_id = load_asset_freshness(manifest, sources_result)
        assert len(rows) == 2
        assert invocation_id == "test-invocation-0001"

    def test_pass_row_has_freshness_fields(self, manifest, sources_result):
        rows, _ = load_asset_freshness(manifest, sources_result)
        row = next(r for r in rows if r.table_name == "students")
        assert row.source_name == "bronze"
        assert row.status == "pass"
        assert row.max_loaded_at == "2026-07-27T11:00:00Z"
        assert row.age_seconds == pytest.approx(3600.0)

    def test_runtime_error_row_has_no_freshness_fields(self, manifest, sources_result):
        rows, _ = load_asset_freshness(manifest, sources_result)
        row = next(r for r in rows if r.table_name == "enrollments")
        assert row.status == "runtime error"
        assert row.max_loaded_at is None
        assert row.age_seconds is None


class TestBuildRunSummary:
    def test_counts_across_models_and_tests(self, manifest, run_results):
        rows, invocation_id, run_started_at = load_check_results(manifest, run_results)
        summary = build_run_summary(rows, invocation_id, run_started_at)
        assert summary.total == 8
        # passed: 2 successful models + 1 passing test = 3
        assert summary.passed == 3
        assert summary.warned == 1
        assert summary.failed == 2  # 1 errored model + 1 failed test
        assert summary.skipped == 2  # 1 skipped model + 1 skipped test
        assert summary.models_built == 2
        assert summary.models_failed == 1


class TestManifestIndex:
    def test_get_falls_back_between_nodes_and_sources(self, manifest):
        index = ManifestIndex(manifest)
        assert index.get("model.education.stg_sis__students") is not None
        assert index.get("source.education.bronze.students") is not None
        assert index.get("nonexistent") is None
