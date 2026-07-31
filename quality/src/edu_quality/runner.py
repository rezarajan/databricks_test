"""Orchestrates one `edu-quality load` invocation: parse dbt artifacts, then
write them via the configured engine (Trino locally, Databricks on Azure).
Kept separate from artifacts.py (pure parsing, no I/O besides reading the
given JSON dicts) and the `*_loader.py` modules (pure engine I/O, no parsing)
so each half stays independently testable.

Engine selection is a simple dispatch on the *type* of `config` passed to
`run_load` -- `trino_loader` and `databricks_loader` expose the identical
`connect`/`ensure_schema`/`ensure_tables`/`replace_invocation` function
surface (mirroring the `Sink` protocol split in `ingestion/cdc`), so adding a
new engine means adding one `_LOADERS` entry, not branching throughout this
module.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from pathlib import Path
from types import ModuleType

from edu_quality import databricks_loader, trino_loader
from edu_quality.artifacts import (
    AssetFreshness,
    CheckResult,
    RunSummary,
    build_run_summary,
    load_asset_freshness,
    load_check_results,
)
from edu_quality.config import DatabricksConfig, TrinoConfig

logger = logging.getLogger(__name__)

EngineConfig = TrinoConfig | DatabricksConfig

_LOADERS: dict[type, ModuleType] = {
    TrinoConfig: trino_loader,
    DatabricksConfig: databricks_loader,
}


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


def run_load(target_dir: Path, config: EngineConfig) -> LoadReport:
    loader = _LOADERS[type(config)]
    sources_path = target_dir / "sources.json"
    has_sources = sources_path.exists()
    check_rows, freshness_rows, summary = parse_artifacts(target_dir)

    conn = loader.connect(config)
    try:
        cur = conn.cursor()
        loader.ensure_schema(cur, config)
        loader.ensure_tables(cur, config)

        loader.replace_invocation(cur, config, "check_results", summary.invocation_id, check_rows)
        if has_sources:
            # freshness_rows carry the invocation_id of sources.json's own
            # `dbt source freshness` run, NOT summary.invocation_id (the
            # `dbt build`/`dbt test` run that produced run_results.json) --
            # these are two separate dbt invocations, so the delete key must
            # match the rows' own id or re-running the loader would append
            # duplicate freshness rows every time instead of replacing them.
            freshness_invocation_id = (
                freshness_rows[0].invocation_id if freshness_rows else summary.invocation_id
            )
            loader.replace_invocation(
                cur, config, "asset_freshness", freshness_invocation_id, freshness_rows
            )
        loader.replace_invocation(cur, config, "run_summary", summary.invocation_id, [summary])
    finally:
        conn.close()

    return LoadReport(
        invocation_id=summary.invocation_id,
        summary=summary,
        check_rows=check_rows,
        freshness_rows=freshness_rows,
        has_sources=has_sources,
    )
