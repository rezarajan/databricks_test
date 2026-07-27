"""Orchestrates one `edu-quality load` invocation: parse dbt artifacts, then
write them via Trino. Kept separate from artifacts.py (pure parsing, no I/O
besides reading the given JSON dicts) and trino_loader.py (pure Trino I/O, no
parsing) so each half stays independently testable.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from pathlib import Path

from edu_quality.artifacts import (
    AssetFreshness,
    CheckResult,
    RunSummary,
    build_run_summary,
    load_asset_freshness,
    load_check_results,
)
from edu_quality.config import TrinoConfig
from edu_quality.trino_loader import connect, ensure_schema, ensure_tables, replace_invocation

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class LoadReport:
    invocation_id: str
    summary: RunSummary
    check_rows: list[CheckResult]
    freshness_rows: list[AssetFreshness]
    has_sources: bool


def _read_json(path: Path) -> dict:
    return json.loads(path.read_text())


def parse_artifacts(target_dir: Path) -> tuple[list[CheckResult], list[AssetFreshness], RunSummary]:
    """Parses manifest.json + run_results.json (+ sources.json if present)
    under target_dir into loader rows. No Trino connection is made here."""
    manifest_path = target_dir / "manifest.json"
    run_results_path = target_dir / "run_results.json"
    sources_path = target_dir / "sources.json"

    if not manifest_path.exists():
        raise FileNotFoundError(f"manifest.json not found in {target_dir}")
    if not run_results_path.exists():
        raise FileNotFoundError(f"run_results.json not found in {target_dir}")

    manifest = _read_json(manifest_path)
    run_results = _read_json(run_results_path)

    check_rows, invocation_id, run_started_at = load_check_results(manifest, run_results)
    summary = build_run_summary(check_rows, invocation_id, run_started_at)

    freshness_rows: list[AssetFreshness] = []
    if sources_path.exists():
        sources_result = _read_json(sources_path)
        freshness_rows, _ = load_asset_freshness(manifest, sources_result)

    return check_rows, freshness_rows, summary


def run_load(target_dir: Path, config: TrinoConfig) -> LoadReport:
    sources_path = target_dir / "sources.json"
    has_sources = sources_path.exists()
    check_rows, freshness_rows, summary = parse_artifacts(target_dir)

    conn = connect(config)
    try:
        cur = conn.cursor()
        ensure_schema(cur, config)
        ensure_tables(cur, config)

        replace_invocation(cur, config, "check_results", summary.invocation_id, check_rows)
        if has_sources:
            replace_invocation(
                cur, config, "asset_freshness", summary.invocation_id, freshness_rows
            )
        replace_invocation(cur, config, "run_summary", summary.invocation_id, [summary])
    finally:
        conn.close()

    return LoadReport(
        invocation_id=summary.invocation_id,
        summary=summary,
        check_rows=check_rows,
        freshness_rows=freshness_rows,
        has_sources=has_sources,
    )
