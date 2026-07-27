"""Pure parsing logic: turns dbt's manifest.json / run_results.json /
sources.json into the row shapes loaded into lakehouse.dq (see
platform/contracts/platform-contract.md and
docs/validation/agent-briefs/G-quality-loader.md). No Trino/dbt dependency --
these are plain dicts read from JSON, so this module is fully unit-testable.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

# dbt always materializes generic tests into the dbt_test__audit schema, so a
# test's own `schema` field is useless for layer derivation -- the real layer
# comes from whatever model/source the test depends on. Model/source schemas
# map directly, with `bronze` (raw CDC landing) relabeled `bronze-source` per
# the brief's naming.
_SCHEMA_LAYER = {
    "bronze": "bronze-source",
    "silver": "silver",
    "gold": "gold",
    "dq": "dq",
}

# Status strings as emitted by dbt's run-results v6 / sources v3 artifacts
# (dbt.artifacts.schemas.results.NodeStatus / TestStatus / FreshnessStatus).
PASSED_STATUSES = {"success", "pass", "partial success"}
WARNED_STATUSES = {"warn"}
FAILED_STATUSES = {"fail", "error", "runtime error"}
SKIPPED_STATUSES = {"skipped"}


@dataclass(frozen=True)
class CheckResult:
    """One row of dq.check_results -- one per executed model/test result."""

    invocation_id: str
    run_started_at: str
    node_id: str
    node_name: str
    resource_type: str
    test_severity: str | None
    status: str
    failures: int | None
    execution_time_s: float
    model_refs: str
    column_name: str | None
    owner: str | None
    layer: str


@dataclass(frozen=True)
class AssetFreshness:
    """One row of dq.asset_freshness -- one per monitored source table."""

    invocation_id: str
    checked_at: str
    source_name: str
    table_name: str
    max_loaded_at: str | None
    age_seconds: float | None
    status: str


@dataclass(frozen=True)
class RunSummary:
    """The single dq.run_summary row for one invocation."""

    invocation_id: str
    run_started_at: str
    total: int
    passed: int
    warned: int
    failed: int
    skipped: int
    models_built: int
    models_failed: int


def _node_owner(node: dict[str, Any]) -> str | None:
    owner = (node.get("meta") or {}).get("owner")
    if owner:
        return owner
    return (node.get("config") or {}).get("meta", {}).get("owner")


class ManifestIndex:
    """Lookup helper over a parsed dbt manifest.json (nodes + sources)."""

    def __init__(self, manifest: dict[str, Any]) -> None:
        self.nodes: dict[str, dict] = manifest.get("nodes", {})
        self.sources: dict[str, dict] = manifest.get("sources", {})

    def get(self, unique_id: str) -> dict[str, Any] | None:
        return self.nodes.get(unique_id) or self.sources.get(unique_id)

    def _dep_ids(self, node: dict[str, Any]) -> list[str]:
        return list((node.get("depends_on") or {}).get("nodes", []))

    def model_refs(self, node: dict[str, Any]) -> str:
        """Comma-joined names of the model(s)/source(s) a test node covers;
        for a model/source node result, just that node's own name."""
        resource_type = node.get("resource_type")
        if resource_type in ("model", "source"):
            return str(node.get("name", ""))
        names = []
        for dep_id in self._dep_ids(node):
            dep = self.get(dep_id)
            names.append(str(dep.get("name", dep_id)) if dep is not None else dep_id)
        return ",".join(names)

    def owner_for(self, node: dict[str, Any]) -> str | None:
        owner = _node_owner(node)
        if owner:
            return owner
        # Generic tests carry no meta of their own; inherit the owner of the
        # first dependency (model/source) that has one.
        for dep_id in self._dep_ids(node):
            dep = self.get(dep_id)
            if dep is not None:
                dep_owner = _node_owner(dep)
                if dep_owner:
                    return dep_owner
        return None

    def layer_for(self, node: dict[str, Any]) -> str:
        resource_type = node.get("resource_type")
        if resource_type == "source":
            return "bronze-source"
        if resource_type == "model":
            return _SCHEMA_LAYER.get(node.get("schema"), node.get("schema") or "unknown")
        if resource_type == "test":
            for dep_id in self._dep_ids(node):
                dep = self.get(dep_id)
                if dep is not None:
                    return self.layer_for(dep)
            return "unknown"
        return _SCHEMA_LAYER.get(node.get("schema"), node.get("schema") or "unknown")


def _missing_node(unique_id: str) -> dict[str, Any]:
    """Fallback stand-in when run_results references a unique_id that (for
    whatever reason) isn't in the manifest, so loading never crashes on a
    single unresolvable row."""
    resource_type = unique_id.split(".", 1)[0] if "." in unique_id else "unknown"
    return {"name": unique_id, "resource_type": resource_type}


def build_check_result(
    result: dict[str, Any],
    index: ManifestIndex,
    invocation_id: str,
    run_started_at: str,
) -> CheckResult:
    unique_id = result["unique_id"]
    node = index.get(unique_id) or _missing_node(unique_id)
    return CheckResult(
        invocation_id=invocation_id,
        run_started_at=run_started_at,
        node_id=unique_id,
        node_name=str(node.get("name", unique_id)),
        resource_type=str(node.get("resource_type", "unknown")),
        test_severity=(node.get("config") or {}).get("severity"),
        status=str(result.get("status", "unknown")),
        failures=result.get("failures"),
        execution_time_s=float(result.get("execution_time") or 0.0),
        model_refs=index.model_refs(node),
        column_name=node.get("column_name"),
        owner=index.owner_for(node),
        layer=index.layer_for(node),
    )


def load_check_results(
    manifest: dict[str, Any], run_results: dict[str, Any]
) -> tuple[list[CheckResult], str, str]:
    """Returns (rows, invocation_id, run_started_at)."""
    index = ManifestIndex(manifest)
    meta = run_results.get("metadata", {})
    invocation_id = str(meta.get("invocation_id") or "unknown")
    run_started_at = str(meta.get("generated_at") or "")
    rows = [
        build_check_result(result, index, invocation_id, run_started_at)
        for result in run_results.get("results", [])
    ]
    return rows, invocation_id, run_started_at


def load_asset_freshness(
    manifest: dict[str, Any], sources_result: dict[str, Any]
) -> tuple[list[AssetFreshness], str]:
    """Returns (rows, invocation_id) parsed from a dbt sources.json (schema
    'sources' v3, written by `dbt source freshness`)."""
    index = ManifestIndex(manifest)
    meta = sources_result.get("metadata", {})
    invocation_id = str(meta.get("invocation_id") or "unknown")
    checked_at = str(meta.get("generated_at") or "")
    rows = []
    for result in sources_result.get("results", []):
        unique_id = result["unique_id"]
        node = index.get(unique_id) or _missing_node(unique_id)
        status = str(result.get("status", "unknown"))
        # Successful freshness checks report max_loaded_at/age; runtime-error
        # rows (SourceFreshnessRuntimeError) only carry unique_id/error/status.
        max_loaded_at = result.get("max_loaded_at")
        age_seconds = result.get("max_loaded_at_time_ago_in_s")
        rows.append(
            AssetFreshness(
                invocation_id=invocation_id,
                checked_at=checked_at,
                source_name=str(node.get("source_name", "")),
                table_name=str(node.get("name", "")),
                max_loaded_at=str(max_loaded_at) if max_loaded_at is not None else None,
                age_seconds=float(age_seconds) if age_seconds is not None else None,
                status=status,
            )
        )
    return rows, invocation_id


def build_run_summary(
    rows: list[CheckResult], invocation_id: str, run_started_at: str
) -> RunSummary:
    total = len(rows)
    passed = sum(1 for r in rows if r.status in PASSED_STATUSES)
    warned = sum(1 for r in rows if r.status in WARNED_STATUSES)
    failed = sum(1 for r in rows if r.status in FAILED_STATUSES)
    skipped = sum(1 for r in rows if r.status in SKIPPED_STATUSES)
    models_built = sum(
        1 for r in rows if r.resource_type == "model" and r.status in PASSED_STATUSES
    )
    models_failed = sum(
        1 for r in rows if r.resource_type == "model" and r.status in FAILED_STATUSES
    )
    return RunSummary(
        invocation_id=invocation_id,
        run_started_at=run_started_at,
        total=total,
        passed=passed,
        warned=warned,
        failed=failed,
        skipped=skipped,
        models_built=models_built,
        models_failed=models_failed,
    )
