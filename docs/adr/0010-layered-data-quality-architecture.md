# ADR-0010: Layered data-quality architecture (dbt tests + dq schema + catalogue surfacing)

Status: Accepted (2026-07-27)

## Context

`instructions.md` requires layered quality controls (schema contracts,
nullability, uniqueness, referential integrity, accepted values, source
freshness, volume anomalies, business invariants, metric validity) and is
explicit that "quality failures must be visible and attributable to
affected assets" and "do not treat a pipeline execution as successful
merely because SQL completed." The reference dataset also deliberately
seeds seven categories of defects (duplicates, missing identifiers, invalid
attendance status, orphaned foreign keys, late-arriving records,
inconsistent district mappings — see `datagen`'s
`sis.dq_injected_defects` ground-truth table) specifically so quality
controls have something real to catch; a design that silently corrected or
filtered these out in transformation would defeat the entire purpose of
seeding them, and `instructions.md` says as much: "these cases must be
identifiable through automated tests and surfaced through the platform
rather than silently corrected."

A single layer (e.g. dbt tests alone) proves detection at build time but
does not give the catalogue, a dashboard, or an on-call engineer a durable,
queryable record of *current* quality state without re-running dbt; a
warehouse table alone (without tests) has no enforcement mechanism deciding
what counts as a failure in the first place.

## Decision

Three layers, each with a distinct responsibility:

1. **Detection — dbt tests**, run at every build:
   - Schema contracts (`contract: enforced` on gold models).
   - Nullability, uniqueness, accepted values, relationships
     (referential integrity) at **warn** severity where the test's entire
     purpose is to surface an intentionally seeded defect (e.g. invalid
     attendance status, orphaned student_id, duplicate student_code) — a
     warn does not fail the build, because the defect's presence is
     expected and by design; it must still be recorded and visible.
   - The same test classes at **error** severity where the condition must
     never occur after dbt's own dedup/typing logic (e.g. a null or
     duplicate primary key in a model after CDC resolution) — these
     represent a transformation bug, not a seeded source defect, and
     should fail the build.
   - Source freshness (`_cdc_extracted_at`, warn_after/error_after)
     catches ingestion staleness, distinct from data-content defects.
   - Business invariants and metric validity as tests on gold marts
     (`attendance_rate` between 0 and 1, `present + absent ≤ enrolled`).
2. **Persistence — the `dq` schema**: a loader (`quality/`, `edu-quality
   load`) parses dbt's `run_results.json` + `manifest.json` after every
   build/test run and writes `dq.check_results` (per-test outcome, with
   severity, row counts where available, and the affected model/column)
   and `dq.asset_freshness` (per-source freshness state). This makes
   quality state a **queryable table**, not something visible only in CI
   logs or dbt Cloud-style run history.
   `models/dq/dq_source_defect_summary` additionally reconciles
   silver-detected defect counts against the datagen ground-truth table
   (`stg_sis__dq_injected_defects`), proving detection recall explicitly.
3. **Surfacing — catalogue + dashboard**: both OpenMetadata/Unity Catalog
   and the "Data Quality" Superset dashboard read `dq.*` to attach
   pass/fail/freshness state to the specific table/column it concerns
   (catalogue) and give operators a working view of failing checks,
   affected datasets, and freshness (dashboard) — per
   `instructions.md`'s Data Quality dashboard requirement.

Rejected alternatives:

* **dbt tests only, no persisted `dq` schema** — detection works, but
  quality state disappears the moment the CI/build log rotates; nothing
  for the catalogue or a dashboard to query without re-parsing artifacts
  ad hoc. Rejected because `instructions.md` requires quality state to be
  a first-class, catalogued, dashboarded concern, not a build-log
  side-effect.
* **A dedicated external DQ tool (e.g. Great Expectations, Soda) instead
  of dbt tests** — would duplicate the model/column metadata dbt already
  has (introducing a second place to define what a "model" and "column"
  are), and neither integrates as directly with dbt's own contract/test
  framework or `manifest.json`-driven catalogue ingestion. dbt tests were
  judged sufficient for the required check categories (all are expressible
  as dbt generic/singular tests); an external tool remains an option for a
  category dbt cannot express, but none was identified.
* **Silently cleaning defects in silver** (e.g. dropping invalid statuses,
  deduping without a flag) — directly contradicts the explicit
  instruction that defects must be "surfaced ... rather than silently
  corrected"; also would make the seeded ground-truth defect table
  unverifiable against silver output.

## Consequences

* Every quality check has one origin (a dbt test) and one persisted
  record (`dq.check_results`), consumed identically by the catalogue and
  the dashboard — no second definition of what "failing" means.
* Warn-vs-error severity is a deliberate, documented modeling choice per
  test, not a blanket policy — reviewers must be able to tell, from the
  test's severity config, whether a given red flag is "expected defect,
  now visible" or "build-breaking bug."
* The `quality/` loader is a required step in the pipeline (`just
  quality`, wired into Lakeflow Jobs/CI after `dbt build`/`dbt test`) —
  skipping it means dbt's test results never reach the catalogue or
  dashboard, which is itself a documented failure mode in
  `docs/runbook.md`.
* A successful `dbt build` (SQL completing) is explicitly not treated as
  "the pipeline succeeded" — the quality load and its resulting
  `dq.check_results` state are the actual success signal surfaced to
  operators and the catalogue.
