#!/usr/bin/env python3
"""End-to-end acceptance validation harness for the education data platform.

Implements the 12 checks from `instructions.md` ("Acceptance test") /
`docs/validation/agent-briefs/J-validation.md`, against the LIVE local stack
described in `platform/contracts/platform-contract.md`. Each check returns
PASS / FAIL / SKIP with a machine-checked reason and evidence (row counts,
ids, ranges) -- no narrative "looks fine" judgments.

Invocation (see justfile `validate` recipe):

    uv run --project scripts python scripts/validate.py

Design notes:
  * Every check is independent and defensive: a missing service/table/file
    produces a clear FAIL (or SKIP for OpenMetadata-gated checks 7/8, plus
    the OM sub-item inside check 1) rather than an uncaught traceback.
  * SKIP is only a legal terminal state for OpenMetadata-dependent checks
    (7 catalogue, 8 lineage) since the catalog profile is optional/RAM-gated
    (ADR-0004) and may not be deployed. All other checks resolve to PASS or
    FAIL -- "not seeded yet" is a FAIL with a fix-it hint, not a SKIP.
  * Checks that need to prove *incremental* behaviour (3: CDC) only invoke
    `edu-datagen tick` / `edu-cdc stream --once` themselves once the
    baseline (snapshot) state they depend on already exists; otherwise they
    fail fast on the missing baseline without mutating anything.
  * Results are written to docs/validation/VALIDATION.md (overwritten each
    run, timestamped) and printed as a human table. Exit code is non-zero if
    any PASS-required check is not PASS.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from collections import deque
from dataclasses import dataclass, field
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import requests

# --------------------------------------------------------------------------
# Config -- env vars mirror platform/contracts/platform-contract.md and .env
# --------------------------------------------------------------------------

REPO_ROOT = Path(__file__).resolve().parent.parent
DBT_DIR = REPO_ROOT / "transform" / "dbt"
DBT_TARGET = DBT_DIR / "target"
DATAGEN_DIR = REPO_ROOT / "datagen"
CDC_DIR = REPO_ROOT / "ingestion" / "cdc"
RUNBOOK = REPO_ROOT / "docs" / "runbook.md"
VALIDATION_MD = REPO_ROOT / "docs" / "validation" / "VALIDATION.md"


def _env(name: str, default: str) -> str:
    return os.environ.get(name, default)


KUBE_CONTEXT = _env("KUBE_CONTEXT", "kind-edu-platform")
NAMESPACE = _env("DATA_PLATFORM_NAMESPACE", "data-platform")

TRINO_HOST = _env("TRINO_HOST", "localhost")
TRINO_PORT = int(_env("TRINO_PORT", "8080"))
TRINO_CATALOG = _env("TRINO_CATALOG", "lakehouse")
TRINO_USER = _env("TRINO_USER", "dbt")

MINIO_ENDPOINT = _env("MINIO_ENDPOINT", "http://localhost:9000")
LAKEKEEPER_URL = _env("LAKEKEEPER_URL", "http://localhost:8181")
SUPERSET_URL = _env("SUPERSET_URL", "http://localhost:8088")
SUPERSET_ADMIN_USERNAME = _env(
    "SUPERSET_ADMIN_USERNAME", _env("SUPERSET_ADMIN_USER", "admin")
)
SUPERSET_ADMIN_PASSWORD = _env("SUPERSET_ADMIN_PASSWORD", "admin_dev_password")

OPENMETADATA_URL = _env("OPENMETADATA_URL", "http://localhost:8585")
OM_JWT_TOKEN = os.environ.get("OM_JWT_TOKEN")

SIS_DB_HOST = _env("SIS_DB_HOST", "localhost")
SIS_DB_PORT = int(_env("SIS_DB_PORT", "5433"))
SIS_DB_NAME = _env("SIS_DB_NAME", "sis")
SIS_DB_USER = _env("SIS_DB_USER", "sis")
SIS_DB_PASSWORD = _env("SIS_DB_PASSWORD", "sis_dev_password")

HTTP_TIMEOUT = 5

# platform/contracts/source-schema.sql -- also the edu-cdc TABLE_ALLOWLIST.
SOURCE_TABLES = [
    "districts",
    "schools",
    "school_district_map",
    "students",
    "classes",
    "enrollments",
    "attendance_events",
    "assessments",
    "assessment_results",
    "dq_injected_defects",
]

# Row-count floors for a `just seed` at the default --scale 1.0 (see
# agent-reports/B-datagen.md: 264,506 attendance rows at scale 1.0 for one
# baseline year). Kept conservative so smaller --scale/--start-year runs
# still pass.
SEED_THRESHOLDS = {
    "districts": 1,
    "schools": 1,
    "school_district_map": 1,
    "students": 100,
    "classes": 1,
    "enrollments": 100,
    "attendance_events": 1000,
    "assessments": 1,
    "assessment_results": 100,
}

CORE_DEPLOYMENTS = [
    "minio",
    "lakekeeper",
    "trino",
    "postgres-source",
    "postgres-platform",
    "redis",
    "superset",
]
CATALOG_PROFILE_DEPLOYMENTS = ["openmetadata", "opensearch"]

# 1:1 with catalog/bootstrap.py LAKEHOUSE_SERVICE / LAKEHOUSE_CATALOG.
OM_LAKEHOUSE_SERVICE = "lakehouse"
OM_LAKEHOUSE_CATALOG = "lakehouse"


# --------------------------------------------------------------------------
# CheckResult plumbing
# --------------------------------------------------------------------------


@dataclass
class CheckResult:
    id: str
    name: str
    status: str  # PASS | FAIL | SKIP
    detail: str
    evidence: list[str] = field(default_factory=list)


def PASS(detail: str) -> tuple[str, str]:
    return ("PASS", detail)


def FAIL(detail: str) -> tuple[str, str]:
    return ("FAIL", detail)


def SKIP(detail: str) -> tuple[str, str]:
    return ("SKIP", detail)


def run_check(id_: str, name: str, fn) -> CheckResult:
    try:
        status, detail = fn()
    except Exception as exc:  # never let one check's crash kill the harness
        status, detail = "FAIL", f"unhandled exception in check: {exc!r}"
    return CheckResult(id=id_, name=name, status=status, detail=detail)


# --------------------------------------------------------------------------
# Trino helpers
# --------------------------------------------------------------------------


def trino_query(sql: str) -> tuple[list[str], list[tuple]]:
    import trino
    import trino.dbapi

    conn = trino.dbapi.connect(
        host=TRINO_HOST,
        port=TRINO_PORT,
        user=TRINO_USER,
        catalog=TRINO_CATALOG,
        http_scheme="http",
    )
    cur = conn.cursor()
    cur.execute(sql)
    rows = cur.fetchall()
    cols = [d[0] for d in cur.description] if cur.description else []
    return cols, rows


def trino_row_count(schema: str, table: str) -> int | None:
    """Returns the row count, or None if the table does not exist."""
    try:
        _, rows = trino_query(f'SELECT count(*) FROM {TRINO_CATALOG}."{schema}"."{table}"')
        return rows[0][0]
    except Exception as exc:
        msg = str(exc)
        if "does not exist" in msg or "TABLE_NOT_FOUND" in msg or "NOT_FOUND" in msg:
            return None
        raise


def trino_columns(schema: str, table: str) -> list[str] | None:
    try:
        cols, _ = trino_query(f'SELECT * FROM {TRINO_CATALOG}."{schema}"."{table}" LIMIT 0')
        return cols
    except Exception as exc:
        msg = str(exc)
        if "does not exist" in msg or "TABLE_NOT_FOUND" in msg or "NOT_FOUND" in msg:
            return None
        raise


# --------------------------------------------------------------------------
# Postgres (source) helpers
# --------------------------------------------------------------------------


def pg_connect():
    import psycopg

    return psycopg.connect(
        host=SIS_DB_HOST,
        port=SIS_DB_PORT,
        user=SIS_DB_USER,
        password=SIS_DB_PASSWORD,
        dbname=SIS_DB_NAME,
        connect_timeout=5,
    )


def pg_source_counts() -> dict[str, int] | str:
    """Returns {table: count} for SOURCE_TABLES, or an error string."""
    try:
        conn = pg_connect()
    except Exception as exc:
        return f"cannot connect to source Postgres {SIS_DB_HOST}:{SIS_DB_PORT}/{SIS_DB_NAME}: {exc}"
    try:
        with conn.cursor() as cur:
            cur.execute("select to_regclass('sis.districts')")
            if cur.fetchone()[0] is None:
                return "sis schema not seeded (sis.districts does not exist)"
            counts = {}
            for t in SOURCE_TABLES:
                cur.execute(f"select count(*) from sis.{t}")
                counts[t] = cur.fetchone()[0]
        return counts
    finally:
        conn.close()


# --------------------------------------------------------------------------
# kubectl helper
# --------------------------------------------------------------------------


def kubectl_json(*args: str) -> tuple[dict | None, str | None]:
    try:
        proc = subprocess.run(
            ["kubectl", "--context", KUBE_CONTEXT, "-n", NAMESPACE, *args, "-o", "json"],
            capture_output=True,
            text=True,
            timeout=20,
        )
    except (FileNotFoundError, subprocess.TimeoutExpired) as exc:
        return None, str(exc)
    if proc.returncode != 0:
        return None, proc.stderr.strip() or f"kubectl exited {proc.returncode}"
    try:
        return json.loads(proc.stdout), None
    except json.JSONDecodeError as exc:
        return None, f"could not parse kubectl JSON output: {exc}"


# --------------------------------------------------------------------------
# dbt manifest helpers
# --------------------------------------------------------------------------

_manifest_cache: dict | None = None


def load_manifest() -> dict | None:
    global _manifest_cache
    if _manifest_cache is not None:
        return _manifest_cache
    path = DBT_TARGET / "manifest.json"
    if not path.exists():
        return None
    _manifest_cache = json.loads(path.read_text())
    return _manifest_cache


def dbt_models_by_schema(manifest: dict, schema_name: str) -> list[str]:
    return sorted(
        n["name"]
        for n in manifest["nodes"].values()
        if n.get("resource_type") == "model" and n.get("schema") == schema_name
    )


# --------------------------------------------------------------------------
# Superset helper (mirrors reporting/superset/import_assets.py)
# --------------------------------------------------------------------------


class SupersetClient:
    def __init__(self, base_url: str, username: str, password: str):
        self.base_url = base_url
        self.session = requests.Session()
        self.access_token = self._login(username, password)
        self.csrf_token = self._fetch_csrf_token()

    def _login(self, username: str, password: str) -> str:
        resp = self.session.post(
            f"{self.base_url}/api/v1/security/login",
            json={"username": username, "password": password, "provider": "db", "refresh": True},
            timeout=15,
        )
        resp.raise_for_status()
        return resp.json()["access_token"]

    def _fetch_csrf_token(self) -> str:
        resp = self.session.get(
            f"{self.base_url}/api/v1/security/csrf_token/",
            headers={"Authorization": f"Bearer {self.access_token}"},
            timeout=15,
        )
        resp.raise_for_status()
        return resp.json()["result"]

    def headers(self) -> dict:
        return {
            "Authorization": f"Bearer {self.access_token}",
            "X-CSRFToken": self.csrf_token,
            "Referer": self.base_url,
        }

    def get(self, path: str, **kwargs):
        return self.session.get(
            f"{self.base_url}{path}", headers=self.headers(), timeout=20, **kwargs
        )

    def post(self, path: str, **kwargs):
        return self.session.post(
            f"{self.base_url}{path}", headers=self.headers(), timeout=60, **kwargs
        )


# --------------------------------------------------------------------------
# OpenMetadata helpers
# --------------------------------------------------------------------------


def om_reachable() -> bool:
    try:
        r = requests.get(f"{OPENMETADATA_URL}/api/v1/system/version", timeout=HTTP_TIMEOUT)
        return r.status_code == 200
    except requests.RequestException:
        return False


def om_headers() -> dict:
    h = {"Content-Type": "application/json"}
    if OM_JWT_TOKEN:
        h["Authorization"] = f"Bearer {OM_JWT_TOKEN}"
    return h


# --------------------------------------------------------------------------
# Check 1: platform services healthy
# --------------------------------------------------------------------------


def check_services_healthy() -> tuple[str, str]:
    lines: list[str] = []
    failures: list[str] = []

    deployments, err = kubectl_json("get", "deployments")
    if deployments is None:
        return FAIL(
            f"kubectl get deployments -n {NAMESPACE} (context {KUBE_CONTEXT}) failed: {err}"
        )
    by_name = {d["metadata"]["name"]: d for d in deployments.get("items", [])}

    for name in CORE_DEPLOYMENTS:
        d = by_name.get(name)
        if d is None:
            failures.append(f"{name}: Deployment not found in namespace {NAMESPACE}")
            continue
        spec_replicas = d["spec"].get("replicas", 1)
        ready = d.get("status", {}).get("readyReplicas", 0)
        line = f"{name}: {ready}/{spec_replicas} ready"
        if ready < 1 or ready < spec_replicas:
            failures.append(line)
        else:
            lines.append(line)

    for name in CATALOG_PROFILE_DEPLOYMENTS:
        d = by_name.get(name)
        if d is None:
            lines.append(f"{name}: not deployed (catalog profile, optional) -- not required")
            continue
        spec_replicas = d["spec"].get("replicas", 0)
        ready = d.get("status", {}).get("readyReplicas", 0)
        if spec_replicas == 0:
            lines.append(f"{name}: scaled to 0/0 (catalog profile down) -- not required")
        elif ready < spec_replicas:
            lines.append(f"{name}: {ready}/{spec_replicas} ready (catalog profile, not required)")
        else:
            lines.append(f"{name}: {ready}/{spec_replicas} ready")

    def http_check(name: str, url: str) -> None:
        try:
            r = requests.get(url, timeout=HTTP_TIMEOUT)
            if r.status_code == 200:
                lines.append(f"{name}: HTTP 200 ({url})")
            else:
                failures.append(f"{name}: HTTP {r.status_code} ({url})")
        except requests.RequestException as exc:
            failures.append(f"{name}: unreachable ({url}) -- {exc.__class__.__name__}")

    http_check("Trino /v1/info", f"http://{TRINO_HOST}:{TRINO_PORT}/v1/info")
    http_check("MinIO /minio/health/live", f"{MINIO_ENDPOINT}/minio/health/live")
    http_check("Lakekeeper /health", f"{LAKEKEEPER_URL}/health")
    http_check("Superset /health", f"{SUPERSET_URL}/health")

    # OpenMetadata: optional -- reported, never counted in `failures`.
    try:
        r = requests.get(f"{OPENMETADATA_URL}/api/v1/system/version", timeout=HTTP_TIMEOUT)
        if r.status_code == 200:
            lines.append("OpenMetadata /api/v1/system/version: HTTP 200 (it's up)")
        else:
            lines.append(
                f"OpenMetadata: HTTP {r.status_code} ({OPENMETADATA_URL}) "
                "-- SKIP (not required for check 1)"
            )
    except requests.RequestException as exc:
        lines.append(
            f"OpenMetadata: unreachable ({OPENMETADATA_URL}) -- SKIP "
            f"({exc.__class__.__name__}: catalog profile crash-looping / not deployed, per brief)"
        )

    detail = "\n".join(lines)
    if failures:
        return FAIL(detail + "\n\nFAILING:\n" + "\n".join(failures))
    return PASS(detail)


# --------------------------------------------------------------------------
# Check 2: source seeded
# --------------------------------------------------------------------------


def check_source_seeded() -> tuple[str, str]:
    counts = pg_source_counts()
    if isinstance(counts, str):
        return FAIL(f"{counts} -- run `just seed`")

    lines: list[str] = []
    failures: list[str] = []
    for table, threshold in SEED_THRESHOLDS.items():
        n = counts.get(table, 0)
        line = f"sis.{table}: {n:,} rows (threshold {threshold:,})"
        (lines if n >= threshold else failures).append(line)

    defect_n = counts.get("dq_injected_defects", 0)
    if defect_n > 0:
        lines.append(f"sis.dq_injected_defects: {defect_n:,} rows")
    else:
        failures.append("sis.dq_injected_defects: 0 rows (expected nonempty ground truth)")

    detail = "\n".join(lines + (["", "BELOW THRESHOLD / MISSING:"] + failures if failures else []))
    if failures:
        return FAIL(detail + "\n\n(run `just seed`, optionally `just tick` to add history)")
    return PASS(detail)


# --------------------------------------------------------------------------
# Check 3: CDC works
# --------------------------------------------------------------------------


def check_cdc_works() -> tuple[str, str]:
    counts = pg_source_counts()
    if isinstance(counts, str):
        return FAIL(f"{counts} -- run `just seed` first")
    if sum(counts.values()) == 0:
        return FAIL("source is seeded but every sis.* table is empty -- run `just seed` first")

    lines: list[str] = []
    bronze_missing: list[str] = []
    bronze_short: list[str] = []
    bronze_counts: dict[str, int] = {}
    for t in SOURCE_TABLES:
        n = trino_row_count("bronze", t)
        if n is None:
            bronze_missing.append(t)
            continue
        bronze_counts[t] = n
        src_n = counts.get(t, 0)
        line = f"bronze.{t}: {n:,} rows (source sis.{t}: {src_n:,})"
        if n >= src_n:
            lines.append(line)
        else:
            bronze_short.append(line)

    if bronze_missing:
        return FAIL(
            "bronze schema/tables missing for: "
            + ", ".join(bronze_missing)
            + " -- run `just ingest` (requires `just seed` first)"
        )
    if bronze_short:
        return FAIL("\n".join(lines + ["", "SHORT OF SOURCE:"] + bronze_short))

    envelope_cols = {"_cdc_op", "_cdc_lsn", "_cdc_extracted_at", "_cdc_source_table"}
    cols = trino_columns("bronze", "attendance_events")
    if cols is None:
        return FAIL("bronze.attendance_events disappeared between checks (race?)")
    missing_cols = envelope_cols - set(cols)
    if missing_cols:
        return FAIL(
            f"bronze.attendance_events missing CDC envelope columns: {sorted(missing_cols)}"
        )
    lines.append(f"envelope columns present on bronze.attendance_events: {sorted(envelope_cols)}")

    # Incremental proof: only attempted once a snapshot baseline is present.
    before_n = bronze_counts["attendance_events"]
    tick = subprocess.run(
        ["uv", "run", "edu-datagen", "tick"],
        cwd=str(DATAGEN_DIR),
        capture_output=True,
        text=True,
        timeout=120,
    )
    if tick.returncode != 0:
        return FAIL(
            "bronze baseline looks good, but the incremental proof step "
            f"(`edu-datagen tick`) failed:\n{tick.stdout}\n{tick.stderr}"
        )
    stream = subprocess.run(
        ["uv", "run", "edu-cdc", "stream", "--once"],
        cwd=str(CDC_DIR),
        capture_output=True,
        text=True,
        timeout=120,
    )
    if stream.returncode != 0:
        return FAIL(
            "bronze baseline looks good, `tick` succeeded, but the incremental "
            f"proof step (`edu-cdc stream --once`) failed:\n{stream.stdout}\n{stream.stderr}"
        )
    after_n = trino_row_count("bronze", "attendance_events")
    _, rows = trino_query(
        f"SELECT count(*) FROM {TRINO_CATALOG}.bronze.attendance_events WHERE _cdc_op != 'r'"
    )
    non_r_rows = rows[0][0]
    if after_n is None or after_n <= before_n or non_r_rows == 0:
        return FAIL(
            "tick + stream --once ran but did not produce new non-snapshot rows "
            f"(before={before_n}, after={after_n}, non_r_rows={non_r_rows})"
        )
    lines.append(
        f"incremental proof: `tick` + `stream --once` -> bronze.attendance_events "
        f"{before_n:,} -> {after_n:,} rows; total rows with _cdc_op != 'r': {non_r_rows:,}"
    )
    return PASS("\n".join(lines))


# --------------------------------------------------------------------------
# Check 4: raw persisted (MinIO bucket has bronze data files)
# --------------------------------------------------------------------------


def check_raw_persisted() -> tuple[str, str]:
    n = trino_row_count("bronze", "attendance_events")
    if n is None:
        return FAIL(
            "bronze.attendance_events does not exist -- run `just seed && just ingest` first"
        )

    lines = []
    failures = []
    for t in ("attendance_events", "students", "dq_injected_defects"):
        try:
            _, rows = trino_query(f'SELECT count(*) FROM {TRINO_CATALOG}.bronze."{t}$files"')
            file_count = rows[0][0]
        except Exception as exc:
            failures.append(f"bronze.{t}$files: query failed: {exc}")
            continue
        line = f'bronze."{t}$files": {file_count} Iceberg data file(s)'
        (lines if file_count >= 1 else failures).append(line)

    if failures:
        return FAIL(
            "\n".join(lines + failures)
            + "\n\n(checked via Trino Iceberg $files metadata tables, which enumerate the "
            "physical MinIO object paths under s3://lakehouse/ backing each table)"
        )
    return PASS(
        "\n".join(lines)
        + "\n\n(verified via Trino Iceberg $files metadata tables -- proves data files "
        "physically exist in the MinIO `lakehouse` bucket, no S3 credentials needed here)"
    )


# --------------------------------------------------------------------------
# Check 5: dbt built (silver + gold nonempty; run_results success)
# --------------------------------------------------------------------------


def check_dbt_built() -> tuple[str, str]:
    manifest = load_manifest()
    if manifest is None:
        return FAIL(f"{DBT_TARGET / 'manifest.json'} not found -- run `just dbt-build`")

    run_results_path = DBT_TARGET / "run_results.json"
    if not run_results_path.exists():
        return FAIL(
            f"{run_results_path} not found -- dbt has never been built; run `just dbt-build`"
        )

    run_results = json.loads(run_results_path.read_text())
    model_failures = [
        r["unique_id"]
        for r in run_results.get("results", [])
        if r["unique_id"].startswith("model.") and r.get("status") not in ("success", "pass")
    ]
    if model_failures:
        return FAIL(f"run_results.json reports failed/errored models: {model_failures}")

    silver_models = dbt_models_by_schema(manifest, "silver")
    gold_models = dbt_models_by_schema(manifest, "gold")
    if not silver_models or not gold_models:
        return FAIL(
            f"manifest has {len(silver_models)} silver and {len(gold_models)} gold models "
            "-- expected both nonempty (check transform/dbt/models parsed correctly)"
        )

    n_results = len(run_results.get("results", []))
    lines: list[str] = [f"run_results.json: {n_results} node results, no model failures"]
    failures: list[str] = []
    for schema_name, models in (("silver", silver_models), ("gold", gold_models)):
        for m in models:
            n = trino_row_count(schema_name, m)
            if n is None:
                failures.append(f"{schema_name}.{m}: table does not exist")
            elif n == 0:
                failures.append(f"{schema_name}.{m}: 0 rows")
            else:
                lines.append(f"{schema_name}.{m}: {n:,} rows")

    if failures:
        return FAIL("\n".join(lines + ["", "MISSING/EMPTY:"] + failures))
    return PASS("\n".join(lines))


# --------------------------------------------------------------------------
# Check 6: quality checks ran and surfaced defects
# --------------------------------------------------------------------------


def check_quality_surfaced() -> tuple[str, str]:
    n = trino_row_count("dq", "check_results")
    if n is None:
        return FAIL(
            "lakehouse.dq.check_results does not exist -- run `just quality` "
            "(requires `just dbt-build` first)"
        )
    if n == 0:
        return FAIL("lakehouse.dq.check_results exists but is empty -- run `just quality`")

    _, rows = trino_query(
        f"SELECT count(*) FROM {TRINO_CATALOG}.dq.check_results WHERE status IN ('warn', 'fail')"
    )
    warn_fail_n = rows[0][0]
    if warn_fail_n == 0:
        return FAIL(
            f"dq.check_results has {n:,} rows but none with status warn/fail -- "
            "quality checks ran but surfaced nothing (are DQ-surfacing tests wired to warn?)"
        )

    defect_summary_n = trino_row_count("dq", "dq_source_defect_summary")
    if defect_summary_n is None:
        return FAIL("dq.dq_source_defect_summary does not exist -- run `just dbt-build`")

    counts = pg_source_counts()
    if isinstance(counts, str):
        return FAIL(f"cannot reconcile against ground truth: {counts}")

    conn = pg_connect()
    try:
        with conn.cursor() as cur:
            cur.execute("select distinct defect_type from sis.dq_injected_defects")
            injected_types = {r[0] for r in cur.fetchall()}
    finally:
        conn.close()

    if not injected_types:
        return FAIL(
            "sis.dq_injected_defects has no distinct defect_type values to reconcile against"
        )

    _, rows = trino_query(
        f"SELECT defect_type, found_count FROM {TRINO_CATALOG}.dq.dq_source_defect_summary"
    )
    found_by_type: dict[str, int] = {}
    for defect_type, found_count in rows:
        found_by_type[defect_type] = found_by_type.get(defect_type, 0) + (found_count or 0)

    missing = sorted(t for t in injected_types if found_by_type.get(t, 0) <= 0)
    lines = [
        f"dq.check_results: {n:,} rows total, {warn_fail_n:,} warn/fail",
        f"dq.dq_source_defect_summary: {defect_summary_n:,} rows",
    ]
    lines += [
        f"  defect_type={t}: found={found_by_type.get(t, 0):,}" for t in sorted(injected_types)
    ]
    if missing:
        return FAIL(
            "\n".join(lines)
            + f"\n\ndefect types injected but with zero detected count: {missing}"
        )
    return PASS("\n".join(lines))


# --------------------------------------------------------------------------
# Check 7: catalogue populated (OpenMetadata; SKIP if not deployed)
# --------------------------------------------------------------------------


def check_catalogue_populated() -> tuple[str, str]:
    if not om_reachable():
        return SKIP(
            f"OpenMetadata unreachable at {OPENMETADATA_URL} -- catalog profile is down/"
            "crash-looping or not deployed (`just local-up -- --with-catalog`); "
            "per brief, SKIP cleanly"
        )
    if not OM_JWT_TOKEN:
        return SKIP(
            "OpenMetadata is reachable but OM_JWT_TOKEN is not set -- cannot authenticate to the "
            "REST API (mint a bot/service-account JWT, see catalog/bootstrap.py header)"
        )
    try:
        r = requests.get(
            f"{OPENMETADATA_URL}/api/v1/tables",
            params={"service": OM_LAKEHOUSE_SERVICE, "limit": 50, "fields": "owners,domains"},
            headers=om_headers(),
            timeout=10,
        )
        r.raise_for_status()
        data = r.json()
    except requests.RequestException as exc:
        return FAIL(f"OM GET /api/v1/tables?service={OM_LAKEHOUSE_SERVICE} failed: {exc}")

    tables = data.get("data", [])
    if not tables:
        return FAIL(
            f"OpenMetadata has 0 tables registered for service '{OM_LAKEHOUSE_SERVICE}' -- "
            "run `just catalog-sync`"
        )
    owned_and_domained = [t for t in tables if t.get("owners") and (t.get("domains") or t.get("domain"))]
    if not owned_and_domained:
        return FAIL(
            f"{len(tables)} lakehouse tables registered in OpenMetadata, but none has both "
            "owner+domain set -- run `just catalog-sync` (bootstrap.py step)"
        )
    example = owned_and_domained[0].get("fullyQualifiedName", owned_and_domained[0].get("name"))
    return PASS(
        f"{len(tables)} lakehouse tables registered in OpenMetadata; "
        f"{len(owned_and_domained)} with owner+domain set (e.g. {example})"
    )


# --------------------------------------------------------------------------
# Check 8: lineage exposed (OpenMetadata; SKIP if not deployed)
# --------------------------------------------------------------------------


def check_lineage_exposed() -> tuple[str, str]:
    if not om_reachable():
        return SKIP(
            f"OpenMetadata unreachable at {OPENMETADATA_URL} -- catalog profile is down/"
            "crash-looping or not deployed; per brief, SKIP cleanly"
        )
    if not OM_JWT_TOKEN:
        return SKIP("OpenMetadata is reachable but OM_JWT_TOKEN is not set -- cannot authenticate")

    fqn = f"{OM_LAKEHOUSE_SERVICE}.{OM_LAKEHOUSE_CATALOG}.gold.agg_attendance_school_daily"
    try:
        r = requests.get(
            f"{OPENMETADATA_URL}/api/v1/lineage/table/name/{fqn}",
            params={"upstreamDepth": 3, "downstreamDepth": 3},
            headers=om_headers(),
            timeout=10,
        )
        r.raise_for_status()
        data = r.json()
    except requests.RequestException as exc:
        return FAIL(f"OM lineage API call for {fqn} failed: {exc}")

    edges = list(data.get("upstreamEdges", [])) + list(data.get("downstreamEdges", []))
    if not edges:
        edges = list(data.get("edges", []))  # older/alternate response shape
    upstream_n = len(data.get("upstreamEdges", []) or [])
    downstream_n = len(data.get("downstreamEdges", []) or [])
    if upstream_n == 0 or downstream_n == 0:
        return FAIL(
            f"{fqn}: lineage graph has upstream={upstream_n}, downstream={downstream_n} edges "
            "-- expected both nonzero; run `just catalog-sync`"
        )

    has_column_lineage = any(
        e.get("lineageDetails", {}).get("columnsLineage") for e in edges if isinstance(e, dict)
    )
    detail = (
        f"{fqn}: upstream_edges={upstream_n}, downstream_edges={downstream_n}, "
        f"column_lineage_present={has_column_lineage}"
    )
    if not has_column_lineage:
        return FAIL(detail + " -- table-level lineage present but no column-level lineage found")
    return PASS(detail)


# --------------------------------------------------------------------------
# Check 9: governed metrics present
# --------------------------------------------------------------------------


def check_governed_metrics() -> tuple[str, str]:
    manifest = load_manifest()
    if manifest is None:
        return FAIL(
            f"{DBT_TARGET / 'manifest.json'} not found -- "
            "run `cd transform/dbt && uv run dbt parse`"
        )

    metrics = manifest.get("metrics", {})
    if not metrics:
        return FAIL("no metrics defined in dbt manifest (models/semantics/_metrics.yml)")
    metric_names = sorted(m.split(".")[-1] for m in metrics)
    lines = [f"{len(metrics)} governed metrics defined in dbt manifest: {metric_names}"]

    mart = "mart_metrics_attendance_school"
    n = trino_row_count("gold", mart)
    if n is None:
        return FAIL(
            "\n".join(lines)
            + f"\ngold.{mart} does not exist -- run `just dbt-build` "
            "(metric DEFINITIONS are present statically, per above; the physical mart is not)"
        )
    if n == 0:
        return FAIL("\n".join(lines) + f"\ngold.{mart} exists but is empty")

    _, rows = trino_query(
        f"SELECT min(attendance_rate), max(attendance_rate) FROM {TRINO_CATALOG}.gold.{mart} "
        "WHERE attendance_rate IS NOT NULL"
    )
    lo, hi = rows[0]
    if lo is None:
        return FAIL("\n".join(lines) + f"\ngold.{mart}: attendance_rate is NULL for all {n:,} rows")
    if lo < 0 or hi > 1:
        return FAIL(
            "\n".join(lines) + f"\ngold.{mart}.attendance_rate out of [0,1]: min={lo} max={hi}"
        )
    lines.append(f"gold.{mart}: {n:,} rows; attendance_rate range=[{lo:.4f}, {hi:.4f}]")
    return PASS("\n".join(lines))


# --------------------------------------------------------------------------
# Check 10: dashboards live
# --------------------------------------------------------------------------


def check_dashboards_live() -> tuple[str, str]:
    try:
        client = SupersetClient(SUPERSET_URL, SUPERSET_ADMIN_USERNAME, SUPERSET_ADMIN_PASSWORD)
    except requests.RequestException as exc:
        return FAIL(f"could not log into Superset at {SUPERSET_URL}: {exc}")

    try:
        r = client.get("/api/v1/dashboard/", params={"q": "(page_size:100)"})
        r.raise_for_status()
        dashboards = r.json().get("result", [])
    except requests.RequestException as exc:
        return FAIL(f"Superset GET /api/v1/dashboard/ failed: {exc}")

    if len(dashboards) < 3:
        return FAIL(
            f"expected >= 3 dashboards, found {len(dashboards)} "
            f"({[d.get('dashboard_title') for d in dashboards]}) -- run `just superset-init`"
        )

    lines = [f"{len(dashboards)} dashboards: {[d.get('dashboard_title') for d in dashboards]}"]
    failures = []
    for d in dashboards:
        title = d.get("dashboard_title", "?")
        dash_id = d["id"]
        try:
            r = client.get(f"/api/v1/dashboard/{dash_id}/charts")
            r.raise_for_status()
            charts = r.json().get("result", [])
        except requests.RequestException as exc:
            failures.append(f"{title}: GET /charts failed: {exc}")
            continue
        if not charts:
            failures.append(f"{title}: has 0 charts")
            continue

        # Imported charts carry `params` (the browser builds the query at
        # render time) but no stored server-side query_context, so
        # GET /chart/{id}/data 400s by design. Exercise the same execution
        # path a dashboard render uses instead: POST /api/v1/chart/data
        # against each chart's backing dataset and require real rows back
        # (Superset -> SQLAlchemy -> Trino -> Iceberg gold/dq).
        # Resolve the dashboard's backing datasets and run each through the
        # same execution path a dashboard render uses (POST /api/v1/chart/data
        # -> SQLAlchemy -> Trino -> Iceberg gold/dq). Imported charts carry
        # `params` (the browser builds the query at render time) but no stored
        # server-side query_context, so GET /chart/{id}/data 400s by design.
        try:
            r = client.get(f"/api/v1/dashboard/{dash_id}/datasets")
            r.raise_for_status()
            datasets = r.json().get("result", [])
        except requests.RequestException as exc:
            failures.append(f"{title}: GET /datasets failed: {exc}")
            continue
        if not datasets:
            failures.append(f"{title}: has 0 datasets")
            continue

        ds_ok = None
        ds_err = None
        for ds in datasets:
            try:
                r = client.get(f"/api/v1/dataset/{ds['id']}")
                r.raise_for_status()
                ds_cols = [
                    c["column_name"] for c in r.json().get("result", {}).get("columns", [])
                ]
            except requests.RequestException as exc:
                ds_err = f"dataset {ds.get('name')}: detail fetch failed: {exc}"
                continue
            if not ds_cols:
                ds_err = f"dataset {ds.get('name')}: no columns"
                continue
            payload = {
                "datasource": {"id": ds["id"], "type": "table"},
                "queries": [{"columns": ds_cols[:1], "metrics": [], "row_limit": 1}],
                "result_format": "json",
                "result_type": "full",
            }
            try:
                r = client.post("/api/v1/chart/data", json=payload)
                if r.status_code == 200:
                    result = r.json().get("result", [{}])
                    if result and result[0].get("data"):
                        ds_ok = ds.get("name", ds["id"])
                        break
                ds_err = f"dataset {ds.get('name')}: HTTP {r.status_code}: {r.text[:120]}"
            except requests.RequestException as exc:
                ds_err = f"dataset {ds.get('name')}: {exc}"
        if ds_ok:
            lines.append(
                f"{title}: dataset '{ds_ok}' returned rows via /api/v1/chart/data "
                f"({len(charts)} charts, {len(datasets)} datasets)"
            )
        else:
            failures.append(f"{title}: no dataset returned rows (last error: {ds_err})")

    if failures:
        return FAIL("\n".join(lines + ["", "FAILING:"] + failures))
    return PASS("\n".join(lines))


# --------------------------------------------------------------------------
# Check 11: metric traceability (static manifest walk)
# --------------------------------------------------------------------------


def check_metric_traceability() -> tuple[str, str]:
    manifest = load_manifest()
    if manifest is None:
        return FAIL(
            f"{DBT_TARGET / 'manifest.json'} not found -- "
            "run `cd transform/dbt && uv run dbt parse`"
        )

    parent_map = manifest.get("parent_map", {})
    start = "model.education.mart_metrics_attendance_school"
    if start not in manifest.get("nodes", {}):
        return FAIL(f"{start} not found in manifest nodes")

    visited = {start}
    parent_of: dict[str, str] = {}
    queue = deque([start])
    target = None
    while queue:
        node = queue.popleft()
        if node.startswith("source.") and node.endswith(".attendance_events"):
            target = node
            break
        for p in parent_map.get(node, []):
            if p not in visited:
                visited.add(p)
                parent_of[p] = node
                queue.append(p)

    if target is None:
        return FAIL(
            f"no lineage path found from {start} back to a source node for attendance_events "
            f"(searched {len(visited)} manifest nodes via parent_map)"
        )

    path = [target]
    cur = target
    while cur != start:
        cur = parent_of[cur]
        path.append(cur)
    path.reverse()

    pretty = [p.split(".", 2)[-1] if p.count(".") >= 2 else p for p in path]
    mart_name = start.split(".")[-1]
    detail = (
        f"lineage path ({len(path)} hops, attendance_rate is computed on {mart_name}):\n  "
        + " -> ".join(pretty)
        + "\n(raw node ids: "
        + " -> ".join(path)
        + ")\nsource table backing this path is sis.attendance_events "
        "(bronze source name 'bronze', per platform/contracts/source-schema.sql)"
    )
    return PASS(detail)


# --------------------------------------------------------------------------
# Check 12: teardown/recreate documented (static)
# --------------------------------------------------------------------------


def check_teardown_documented() -> tuple[str, str]:
    if not RUNBOOK.exists():
        return FAIL(f"{RUNBOOK} not found")
    text = RUNBOOK.read_text()
    needed = ["just local-up", "just local-down"]
    missing = [n for n in needed if n not in text]
    if missing:
        return FAIL(f"{RUNBOOK} does not document: {missing}")
    return PASS(
        f"{RUNBOOK.relative_to(REPO_ROOT)} section 2 ('Start / stop / reset the local platform') "
        "documents both `just local-up` (recreate) and `just local-down` (teardown)"
    )


# --------------------------------------------------------------------------
# Registry / output
# --------------------------------------------------------------------------

CHECKS: list[tuple[str, str, Any]] = [
    ("1", "platform services healthy", check_services_healthy),
    ("2", "source seeded", check_source_seeded),
    ("3", "CDC works", check_cdc_works),
    ("4", "raw persisted (MinIO)", check_raw_persisted),
    ("5", "dbt built (silver + gold)", check_dbt_built),
    ("6", "quality checks surfaced defects", check_quality_surfaced),
    ("7", "catalogue populated (OpenMetadata)", check_catalogue_populated),
    ("8", "lineage exposed (OpenMetadata)", check_lineage_exposed),
    ("9", "governed metrics present", check_governed_metrics),
    ("10", "dashboards live (Superset)", check_dashboards_live),
    ("11", "metric traceability (manifest lineage)", check_metric_traceability),
    ("12", "teardown/recreate documented", check_teardown_documented),
]

# SKIP is only a legal terminal state for these two (OpenMetadata-gated).
ALLOWED_SKIP_IDS = {"7", "8"}


def write_validation_md(results: list[CheckResult], started_at: datetime) -> None:
    lines = [
        "# Validation run",
        "",
        f"Generated by `scripts/validate.py` at {started_at.isoformat()}.",
        "",
        "| # | Check | Status |",
        "|---|-------|--------|",
    ]
    for r in results:
        lines.append(f"| {r.id} | {r.name} | {r.status} |")
    lines.append("")
    lines.append(
        "SKIP is only a legal terminal state for checks 7/8 (OpenMetadata catalogue/lineage) "
        "-- everything else must resolve to PASS or FAIL."
    )
    lines.append("")
    for r in results:
        lines.append(f"## {r.id}. {r.name} -- {r.status}")
        lines.append("")
        lines.append("```")
        lines.append(r.detail)
        lines.append("```")
        lines.append("")
    VALIDATION_MD.parent.mkdir(parents=True, exist_ok=True)
    VALIDATION_MD.write_text("\n".join(lines) + "\n")


def print_table(results: list[CheckResult]) -> None:
    width = max(len(r.name) for r in results) + 2
    print(f"{'#':<3} {'CHECK':<{width}} STATUS")
    print("-" * (3 + width + 8))
    for r in results:
        print(f"{r.id:<3} {r.name:<{width}} {r.status}")
    print()
    for r in results:
        print(f"--- {r.id}. {r.name} [{r.status}] ---")
        print(r.detail)
        print()


def main() -> int:
    started_at = datetime.now(UTC)
    results = [run_check(id_, name, fn) for id_, name, fn in CHECKS]

    print_table(results)
    write_validation_md(results, started_at)
    print(f"Evidence written to {VALIDATION_MD.relative_to(REPO_ROOT)}")

    exit_code = 0
    for r in results:
        if r.status == "FAIL" or r.status == "SKIP" and r.id not in ALLOWED_SKIP_IDS:
            exit_code = 1

    n_pass = sum(1 for r in results if r.status == "PASS")
    n_fail = sum(1 for r in results if r.status == "FAIL")
    n_skip = sum(1 for r in results if r.status == "SKIP")
    print(f"Summary: {n_pass} PASS, {n_fail} FAIL, {n_skip} SKIP -> exit {exit_code}")
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
