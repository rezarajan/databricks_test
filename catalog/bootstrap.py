#!/usr/bin/env python3
"""Idempotent OpenMetadata bootstrap for the education data platform (slice I).

Creates/updates, via the OM REST API directly (no ingestion framework
needed for this part):

  * Domains:          `education`, `platform-quality`
  * Teams:            `data-platform`, `education-analytics`
  * Classifications:  `PII` (tag `Sensitive`), `Tier` (tag `Gold`)
  * Ownership/domain/tag assignment on the lakehouse gold + dq tables and the
    Superset dashboards (run AFTER the ingestion recipes in sync.sh, since
    those entities must already exist to be patched)
  * Curated table + column descriptions on the `sis-postgres` service, since
    platform/contracts/source-schema.sql carries no native `COMMENT ON`
    metadata for the postgres-source.yaml recipe to pick up automatically.

Every step is a create-or-update (PUT) or a JSON Patch "add" (which replaces
existing values per RFC 6902), so re-running this script converges rather
than erroring or duplicating. Steps are independent: one failing (e.g. an
asset that hasn't been ingested yet) is logged and does not stop the rest.

Env vars:
  OPENMETADATA_URL   default http://localhost:8585
  OM_JWT_TOKEN       bot/service-account JWT (required, no default)
"""

from __future__ import annotations

import logging
import os
import sys
from typing import Any

import requests

logging.basicConfig(
    level=os.environ.get("LOG_LEVEL", "INFO"),
    format="%(levelname)-7s %(message)s",
)
log = logging.getLogger("bootstrap")

OM_URL = os.environ.get("OPENMETADATA_URL", "http://localhost:8585").rstrip("/")
OM_API = f"{OM_URL}/api/v1"
OM_JWT_TOKEN = os.environ.get("OM_JWT_TOKEN")
TIMEOUT = 30

SESSION = requests.Session()
FAILURES: list[str] = []


class BootstrapError(RuntimeError):
    """Raised for a single step's failure; caught per-step so the rest of the
    script still runs (see `step()`)."""


def _headers(content_type: str = "application/json") -> dict[str, str]:
    if not OM_JWT_TOKEN:
        raise BootstrapError(
            "OM_JWT_TOKEN is not set. Mint a bot/service-account JWT on the "
            "OpenMetadata server (Settings -> Bots, or the `admin` user's "
            "personal access token) and export it before running bootstrap.py."
        )
    return {"Authorization": f"Bearer {OM_JWT_TOKEN}", "Content-Type": content_type}


def _get(path: str, params: dict | None = None) -> dict | None:
    resp = SESSION.get(f"{OM_API}{path}", headers=_headers(), params=params, timeout=TIMEOUT)
    if resp.status_code == 404:
        return None
    resp.raise_for_status()
    return resp.json()


def _put(path: str, body: dict) -> dict:
    resp = SESSION.put(f"{OM_API}{path}", headers=_headers(), json=body, timeout=TIMEOUT)
    resp.raise_for_status()
    return resp.json()


def _patch(path: str, ops: list[dict]) -> dict:
    resp = SESSION.patch(
        f"{OM_API}{path}",
        headers=_headers("application/json-patch+json"),
        json=ops,
        timeout=TIMEOUT,
    )
    resp.raise_for_status()
    return resp.json()


def step(description: str):
    """Decorator-free helper: run `fn()`, log + record failure, keep going."""

    def _runner(fn):
        try:
            fn()
            log.info("OK   %s", description)
        except Exception as exc:  # noqa: BLE001 - deliberately broad, see module docstring
            log.error("FAIL %s: %s", description, exc)
            FAILURES.append(description)

    return _runner


# ── Domains ──────────────────────────────────────────────────────────────────
# Slugs match platform/contracts/platform-contract.md's "Identity/ownership
# conventions" (`education` = business data, `platform-quality` = dq schema).

DOMAINS = [
    {
        "name": "education",
        "displayName": "Education",
        "description": (
            "Business-facing student information: enrollment, attendance, and "
            "assessment data and the marts/dashboards built on it."
        ),
        "domainType": "Consumer-aligned",
    },
    {
        "name": "platform-quality",
        "displayName": "Platform Quality",
        "description": (
            "Data-quality monitoring for the platform itself: dbt test "
            "results, freshness, and injected-defect reconciliation (the `dq` "
            "schema and the Data Quality dashboard)."
        ),
        "domainType": "Aggregate",
    },
]


def ensure_domain(d: dict) -> None:
    _put("/domains", d)


# ── Teams ────────────────────────────────────────────────────────────────────
# Slugs match `meta.owner` values already set throughout transform/dbt models.

TEAMS = [
    {
        "name": "data-platform",
        "displayName": "Data Platform",
        "description": "Owns ingestion, the lakehouse, and platform quality tooling.",
        "teamType": "Group",
    },
    {
        "name": "education-analytics",
        "displayName": "Education Analytics",
        "description": "Owns dbt marts, governed metrics, and BI dashboards for education "
        "stakeholders.",
        "teamType": "Group",
    },
]


def ensure_team(t: dict) -> None:
    _put("/teams", t)


# ── Classification / tags ───────────────────────────────────────────────────

CLASSIFICATIONS = [
    {
        "classification": {
            "name": "PII",
            "displayName": "PII",
            "description": "Personally identifiable information about a student.",
        },
        "tags": [
            {
                "name": "Sensitive",
                "displayName": "Sensitive",
                "description": "Student name or date of birth. Access should be "
                "restricted/masked in BI tools.",
            }
        ],
    },
    {
        "classification": {
            "name": "Tier",
            "displayName": "Tier",
            "description": "Data product maturity/reliability tier.",
        },
        "tags": [
            {
                "name": "Gold",
                "displayName": "Gold",
                "description": "Governed reporting mart or metric table "
                "(transform/dbt models/marts, `+schema: gold`).",
            }
        ],
    },
]


def ensure_classification_and_tags(entry: dict) -> None:
    classification = entry["classification"]
    _put("/classifications", classification)
    for tag in entry["tags"]:
        _put("/tags", {**tag, "classification": classification["name"]})


PII_TAG = "PII.Sensitive"
GOLD_TIER_TAG = "Tier.Gold"


# ── Asset domain/owner/tag assignment ───────────────────────────────────────
# FQN shape for the Trino/Iceberg connector: <service>.<database>.<schema>.<table>,
# where "database" == the Trino catalog name (`lakehouse`), so `lakehouse` is
# repeated: e.g. lakehouse.lakehouse.gold.dim_student.

LAKEHOUSE_SERVICE = "lakehouse"
LAKEHOUSE_CATALOG = "lakehouse"  # Trino catalog name; also the OM "database" segment

GOLD_TABLES = [
    "dim_district",
    "dim_school",
    "dim_student",
    "dim_class",
    "dim_date",
    "fct_enrollment",
    "fct_attendance",
    "fct_assessment_result",
    "agg_attendance_school_daily",
    "agg_attendance_district_daily",
    "agg_attendance_grade_daily",
    "agg_assessment_school",
    "mart_metrics_attendance_school",
    "mart_metrics_attendance_district",
    "mart_metrics_overall",
    "mart_student_participation",
    "mart_intervention_impact",
]

# dq_source_defect_summary is a dbt model (transform/dbt/models/dq); the other
# three are written directly by quality/src/edu_quality/trino_loader.py (not
# dbt models), so dbt.yaml's ingestion will never set their owner -- bootstrap
# is the only place that happens.
DQ_TABLES = [
    "dq_source_defect_summary",
    "check_results",
    "asset_freshness",
    "run_summary",
]

# Student PII columns to tag (brief: "PII (student names/dob)"). Keys are
# (service, database, "<schema>.<table>") -- FQN = service.database.schema.table.
PII_TABLE_COLUMNS = {
    ("sis-postgres", os.environ.get("SIS_DB_NAME", "sis"), "sis.students"): [
        "first_name",
        "last_name",
        "date_of_birth",
    ],
    (LAKEHOUSE_SERVICE, LAKEHOUSE_CATALOG, "gold.dim_student"): [
        "first_name",
        "last_name",
        "date_of_birth",
    ],
}

DASHBOARDS = [
    {"title": "Executive Overview", "domain": "education", "owner_team": "education-analytics"},
    {"title": "Attendance Operations", "domain": "education", "owner_team": "education-analytics"},
    {"title": "Data Quality", "domain": "platform-quality", "owner_team": "data-platform"},
]


def _entity_ref_id(entity_type: str, name: str) -> str | None:
    """Resolve a domain/team name to its id, or None if it doesn't exist yet."""
    endpoint = {"domain": "/domains/name/", "team": "/teams/name/"}[entity_type]
    data = _get(f"{endpoint}{name}")
    return data["id"] if data else None


def _table_fqn(schema: str, table: str) -> str:
    return f"{LAKEHOUSE_SERVICE}.{LAKEHOUSE_CATALOG}.{schema}.{table}"


def assign_table(
    schema: str, table: str, *, domain_name: str, owner_team: str, extra_tag: str | None = None
) -> None:
    fqn = _table_fqn(schema, table)
    entity = _get(f"/tables/name/{fqn}")
    if entity is None:
        raise BootstrapError(f"table {fqn} not found -- run recipes/trino-lakehouse.yaml first")

    domain_id = _entity_ref_id("domain", domain_name)
    team_id = _entity_ref_id("team", owner_team)
    if domain_id is None or team_id is None:
        raise BootstrapError(
            f"domain '{domain_name}' or team '{owner_team}' missing -- "
            "run domain/team bootstrap first"
        )

    ops = [
        {"op": "add", "path": "/domains", "value": [{"id": domain_id, "type": "domain"}]},
        {"op": "add", "path": "/owners", "value": [{"id": team_id, "type": "team"}]},
    ]
    tag_fqns = [GOLD_TIER_TAG] if extra_tag == "gold" else []
    if tag_fqns:
        ops.append(
            {
                "op": "add",
                "path": "/tags",
                "value": [
                    {
                        "tagFQN": t,
                        "source": "Classification",
                        "labelType": "Manual",
                        "state": "Confirmed",
                    }
                    for t in tag_fqns
                ],
            }
        )
    _patch(f"/tables/{entity['id']}", ops)


def tag_columns(service: str, database: str, schema_dot_table: str, columns: list[str]) -> None:
    fqn = f"{service}.{database}.{schema_dot_table}"
    entity = _get(f"/tables/name/{fqn}", params={"fields": "columns"})
    if entity is None:
        raise BootstrapError(f"table {fqn} not found -- run the matching ingestion recipe first")

    ops = []
    for idx, col in enumerate(entity.get("columns", [])):
        if col["name"] in columns:
            ops.append(
                {
                    "op": "add",
                    "path": f"/columns/{idx}/tags",
                    "value": [
                        {
                            "tagFQN": PII_TAG,
                            "source": "Classification",
                            "labelType": "Manual",
                            "state": "Confirmed",
                        }
                    ],
                }
            )
    if not ops:
        raise BootstrapError(f"none of {columns} found on {fqn}")
    _patch(f"/tables/{entity['id']}", ops)


def assign_dashboard(title: str, *, domain_name: str, owner_team: str) -> None:
    data = _get(
        "/dashboards", params={"service": "superset", "limit": 200, "fields": "owners,domains"}
    )
    if not data:
        raise BootstrapError(
            "no dashboards found for service 'superset' -- run recipes/superset.yaml first"
        )

    match = next((d for d in data.get("data", []) if d.get("displayName") == title), None)
    if match is None:
        raise BootstrapError(f"dashboard '{title}' not found under service 'superset'")

    domain_id = _entity_ref_id("domain", domain_name)
    team_id = _entity_ref_id("team", owner_team)
    if domain_id is None or team_id is None:
        raise BootstrapError(
            f"domain '{domain_name}' or team '{owner_team}' missing -- "
            "run domain/team bootstrap first"
        )

    ops = [
        {"op": "add", "path": "/domains", "value": [{"id": domain_id, "type": "domain"}]},
        {"op": "add", "path": "/owners", "value": [{"id": team_id, "type": "team"}]},
    ]
    _patch(f"/dashboards/{match['id']}", ops)


# ── SIS Postgres descriptions ────────────────────────────────────────────────
# Adapted from transform/dbt/models/staging/sources.yml (the bronze CDC-feed
# descriptions), reworded for the operational table they originate from, since
# platform/contracts/source-schema.sql has no native COMMENT ON metadata.

SIS_TABLE_DESCRIPTIONS: dict[str, dict[str, Any]] = {
    "districts": {
        "description": "School district reference data.",
        "columns": {
            "district_id": "Surrogate primary key (Postgres identity column).",
            "district_code": "Natural key, e.g. 'D-001'.",
            "district_name": "Display name of the district.",
            "region": "One of North/South/East/West.",
        },
    },
    "schools": {
        "description": (
            "School reference data. `district_id` is the school's OWN claimed "
            "district and is deliberately NOT a real foreign key -- it may "
            "disagree with `school_district_map` (the district_mismatch DQ case)."
        ),
        "columns": {
            "school_id": "Surrogate primary key.",
            "school_code": "Natural key, e.g. 'S-0001'.",
            "school_name": "Display name of the school.",
            "district_id": (
                "District claimed by the schools table itself; may disagree "
                "with `school_district_map` by design (district_mismatch DQ case)."
            ),
            "school_type": "One of primary/secondary/combined.",
            "school_profile": (
                "Narrative archetype driving baseline attendance/assessment "
                "level + volatility: thriving/steady/struggling/turnaround. "
                "A 'turnaround' school is a formerly 'struggling' school "
                "that received an intervention (sis.interventions)."
            ),
            "opened_on": "Date the school opened.",
        },
    },
    "school_district_map": {
        "description": (
            "Secondary administrative school-to-district mapping maintained "
            "independently of `schools.district_id`, deliberately allowed to "
            "disagree with it (district_mismatch DQ case). Composite natural "
            "key (school_id, valid_from)."
        ),
        "columns": {
            "school_id": "Logical FK to sis.schools (unenforced at source).",
            "district_id": "District this mapping asserts for the school.",
            "valid_from": "Effective date of this mapping row.",
        },
    },
    "interventions": {
        "description": (
            "Intervention-impact showcase: one row per school-level "
            "intervention event. Only a deterministic subset of 'struggling' "
            "schools have one (they become 'turnaround' in sis.schools); "
            "matched 'struggling' schools with no row here are the untreated "
            "controls."
        ),
        "columns": {
            "intervention_id": "Surrogate primary key.",
            "school_id": "Logical FK to sis.schools (unenforced at source).",
            "intervention_type": (
                "e.g. attendance_task_force / tutoring_program / "
                "leadership_change / extended_learning_time."
            ),
            "start_date": (
                "Date the intervention began; post-intervention lift ramps "
                "up gradually from here (never a step change)."
            ),
            "description": "Free-text description of the intervention.",
        },
    },
    "students": {
        "description": (
            "Student master data. `student_code` is nullable on purpose "
            "(missing_identifier DQ case); no uniqueness constraint exists on "
            "it at source (duplicate_record DQ case)."
        ),
        "columns": {
            "student_id": "Surrogate primary key.",
            "student_code": "Natural key; NULLABLE on purpose (missing_identifier DQ case).",
            "first_name": "Student given name.",
            "last_name": "Student family name.",
            "date_of_birth": "Student date of birth.",
            "gender": "One of F/M/X.",
        },
    },
    "classes": {
        "description": 'A "form"/homeroom section within a school and academic year.',
        "columns": {
            "class_id": "Surrogate primary key.",
            "school_id": "Logical FK to sis.schools (unenforced at source).",
            "academic_year": "Calendar-year-style academic year label, e.g. '2025'.",
            "grade_level": "Grade/form number, 1..13.",
            "class_name": "Display name, e.g. 'Form 3A'.",
        },
    },
    "enrollments": {
        "description": "Student membership in a class for an academic year.",
        "columns": {
            "enrollment_id": "Surrogate primary key.",
            "student_id": "Logical FK to sis.students (unenforced; possible orphan).",
            "withdrawn_on": "NULL while the enrollment is active.",
            "status": "One of active/withdrawn/transferred/graduated.",
        },
    },
    "attendance_events": {
        "description": (
            "Daily attendance records. `status` includes intentionally "
            "invalid values (invalid_attendance_status DQ case); `recorded_at` "
            "may lag `attendance_date` by design (late_arriving DQ case); "
            "duplicate natural keys (student_id, attendance_date, class_id) "
            "are injected on purpose (duplicate_record DQ case). Highest-"
            "volume transactional table in the source system."
        ),
        "columns": {
            "attendance_id": "Surrogate primary key.",
            "student_id": "Logical FK to sis.students (unenforced; orphaned_fk DQ case).",
            "status": "Raw status code; valid values P/A/L/E, invalid values injected on purpose.",
            "recorded_at": "When the event was recorded; may postdate attendance_date by "
            "days (late_arriving DQ case).",
        },
    },
    "assessments": {
        "description": "Assessment/test definitions.",
        "columns": {
            "assessment_id": "Surrogate primary key.",
            "assessment_code": "Natural key, e.g. 'MATH-2025-T1'.",
            "subject": "One of mathematics/english/science.",
            "term": "1..3.",
            "max_score": "Maximum possible score for this assessment.",
        },
    },
    "assessment_results": {
        "description": (
            "Per-student assessment scores. `score` NULL means the student "
            "was registered but did not sit the assessment (used for the "
            "assessment participation metric); orphaned student_id values are "
            "injected on purpose (orphaned_fk DQ case)."
        ),
        "columns": {
            "result_id": "Surrogate primary key.",
            "assessment_id": "Logical FK to sis.assessments (unenforced).",
            "student_id": "Logical FK to sis.students (unenforced; orphaned_fk DQ case).",
            "score": "NULL = registered but did not sit.",
        },
    },
    "dq_injected_defects": {
        "description": (
            "Ground-truth log written by the datagen seeding process: every "
            "DQ defect it deliberately injected (defect_type, table_name, "
            "record_pk, note, injected_at). This is what "
            "dq.dq_source_defect_summary reconciles silver-layer 'found' "
            "flags against."
        ),
        "columns": {
            "defect_type": (
                "One of duplicate_record, missing_identifier, "
                "invalid_attendance_status, orphaned_fk, late_arriving, "
                "district_mismatch."
            ),
            "table_name": "The sis.* table the defect was injected into.",
            "record_pk": "Primary key (as text) of the affected record.",
            "note": "Free-text description of the injected defect.",
        },
    },
}


def describe_sis_table(table: str, spec: dict[str, Any]) -> None:
    fqn = f"sis-postgres.{os.environ.get('SIS_DB_NAME', 'sis')}.sis.{table}"
    entity = _get(f"/tables/name/{fqn}", params={"fields": "columns"})
    if entity is None:
        raise BootstrapError(f"table {fqn} not found -- run recipes/postgres-source.yaml first")

    ops = [{"op": "add", "path": "/description", "value": spec["description"]}]
    for idx, col in enumerate(entity.get("columns", [])):
        col_description = spec["columns"].get(col["name"])
        if col_description:
            ops.append(
                {"op": "add", "path": f"/columns/{idx}/description", "value": col_description}
            )
    _patch(f"/tables/{entity['id']}", ops)


def main() -> int:
    log.info("OpenMetadata API: %s", OM_API)

    if not OM_JWT_TOKEN:
        log.error(
            "OM_JWT_TOKEN is not set -- every step below needs it. Mint a "
            "bot/service-account JWT on the OpenMetadata server (Settings -> "
            "Bots, or the `admin` user's personal access token), export "
            "OM_JWT_TOKEN, and re-run."
        )
        return 1

    for d in DOMAINS:
        step(f"domain '{d['name']}'")(lambda d=d: ensure_domain(d))

    for t in TEAMS:
        step(f"team '{t['name']}'")(lambda t=t: ensure_team(t))

    for c in CLASSIFICATIONS:
        name = c["classification"]["name"]
        step(f"classification '{name}' + tags")(lambda c=c: ensure_classification_and_tags(c))

    for table in GOLD_TABLES:
        step(f"assign domain/owner/tier to gold.{table}")(
            lambda table=table: assign_table(
                "gold",
                table,
                domain_name="education",
                owner_team="education-analytics",
                extra_tag="gold",
            )
        )

    for table in DQ_TABLES:
        step(f"assign domain/owner to dq.{table}")(
            lambda table=table: assign_table(
                "dq", table, domain_name="platform-quality", owner_team="data-platform"
            )
        )

    for (service, database, schema_table), columns in PII_TABLE_COLUMNS.items():
        step(f"tag PII columns on {service}.{database}.{schema_table}")(
            lambda service=service, database=database, schema_table=schema_table, columns=columns: (
                tag_columns(service, database, schema_table, columns)
            )
        )

    for dash in DASHBOARDS:
        step(f"assign domain/owner to dashboard '{dash['title']}'")(
            lambda dash=dash: assign_dashboard(
                dash["title"], domain_name=dash["domain"], owner_team=dash["owner_team"]
            )
        )

    for table, spec in SIS_TABLE_DESCRIPTIONS.items():
        step(f"describe sis-postgres.sis.{table}")(
            lambda table=table, spec=spec: describe_sis_table(table, spec)
        )

    if FAILURES:
        log.error("%d step(s) failed:", len(FAILURES))
        for f in FAILURES:
            log.error("  - %s", f)
        return 1

    log.info("bootstrap complete, no failures.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
