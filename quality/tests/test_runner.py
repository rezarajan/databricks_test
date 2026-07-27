from __future__ import annotations

from pathlib import Path

import pytest

from edu_quality.runner import parse_artifacts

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
