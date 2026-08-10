# TASK_PROGRESS

Execution tracker for `instructions.md`. Any agent resuming work MUST read, in
order: `instructions.md`, this file, `platform/contracts/*`. Update the status
column and the log at the bottom after every completed step. Keep the repo
runnable after each slice. Never mark a step `done` without evidence (command
output, file paths) noted in the log.

Status legend: `todo` · `wip` · `done` · `blocked`

## Environment facts (verified 2026-07-27)

* Host: Linux, 16 cores, ~8 GiB free RAM → local stack must be memory-frugal.
* Available: git, docker 29, kind 0.31, helm, kubectl, just 1.55, uv 0.11, python 3.14.
* Installed by us: OpenTofu 1.10.6 at `~/.local/bin/tofu`. dbt via uv per-project.
* No Azure credentials in this environment → Azure IaC is authored and
  `tofu validate`d (init -backend=false), not applied. Local kind stack is the
  executable acceptance path.

## Key decisions (full ADRs in docs/adr/)

1. Local CDC = custom Python service using Postgres logical decoding
   (wal2json) → PyIceberg appends to bronze via Lakekeeper REST. Airbyte is too
   heavy for 8 GiB; the ingestion contract (platform/contracts) keeps it
   swappable.
2. Iceberg REST catalog = Lakekeeper; query engine = Trino; storage = MinIO.
3. Metrics = dbt semantic-layer YAML definitions (governed, version-controlled)
   PLUS materialized gold metric marts that Superset queries. Superset holds no
   business logic.
4. Quality = dbt tests (contracts, uniqueness, RI, accepted values, freshness,
   volume) + `quality/` loader that persists run_results into `lakehouse.dq.*`
   tables powering the DQ dashboard and OpenMetadata.
5. Catalogue = OpenMetadata locally (Unity Catalog on Azure); lineage via
   OpenMetadata dbt + Trino + Superset ingestion recipes.

## Phase 0 — Foundation (owner: orchestrator)

- [x] git init, directory skeleton
- [x] platform/contracts/{source-schema.sql, platform-contract.md, cdc-envelope.md}
- [x] Install OpenTofu 1.10.6
- [x] TASK_PROGRESS.md (this file)
- [x] CLAUDE.md + .claude/agents/* (Claude project setup)
- [x] .gitignore, README stub, justfile skeleton
- [x] Agent briefs written to docs/validation/agent-briefs/

## Phase 1 — Parallel authoring (Sonnet sub-agents)

| ID | Slice | Deliverables | Where | Status |
|----|-------|--------------|-------|--------|
| A | Azure OpenTofu | modules for RG, network+private endpoints+DNS, ADLS Gen2, Databricks ws, Unity Catalog (metastore, storage credential, external locations, catalogs), DBX SQL warehouse, identities/RBAC, Key Vault, ACR, Container Apps for Superset, PG Flexible Server, Redis, Log Analytics+diagnostics; env composition `envs/dev`; pinned providers; remote-state ready; `tofu fmt` + `tofu validate` clean | `infra/azure/` | done |
| B | Datagen | uv project; deterministic seeded generator (`--seed`, `--scale`) creating sis schema + history incl. ALL DQ defect cases (duplicates, null student_code, invalid status, orphans, late-arriving, district mismatch); incremental "day tick" mode `--tick` for CDC demo | `datagen/` | done |
| C | Local k8s | kind cluster config + kustomize/manifests for MinIO, Lakekeeper, Trino, Postgres source (wal_level=logical, wal2json), Postgres superset, Redis, Superset, OpenMetadata; resource limits sized for 8 GiB; k8s Secrets; NodePort/port-forward map per platform-contract.md | `infra/local/` | done |
| D | CDC ingestion | uv project; snapshot + wal2json streaming → bronze Iceberg (envelope per cdc-envelope.md); idempotent; table allowlist from contract; `ingest snapshot` / `ingest stream --once` CLIs | `ingestion/cdc/` | done |
| E | dbt project | dbt-core+dbt-trino; sources on bronze with freshness; silver staging (dedupe, type, flag DQ); gold dims/facts/aggs per instructions; semantic models+metrics; contracts+tests incl. DQ-surfacing tests (warn-level on injected defects); exposures for dashboards; docs | `transform/dbt/` | done |
| F | Docs | architecture.md, mermaid diagram, ADRs (tool choices, boundaries, portability), runbook, local→Azure migration notes, Azure cost guidance | `docs/` | done |

## Phase 2 — Integration (sequential, orchestrator + agents)

- [x] G: quality/ loader: parse dbt `run_results.json` + `manifest.json` → write `dq.check_results`, `dq.asset_freshness` via Trino; feeds DQ dashboard (`quality/`)
- [x] H: Superset assets-as-code: DB connection (Trino), datasets on gold+dq, 3 dashboards (Executive, Attendance Ops, Data Quality); import script via Superset API (`reporting/superset/`)
- [x] I: OpenMetadata ingestion recipes: Postgres source, Trino/lakehouse, dbt artifacts (descriptions/lineage/tests), Superset; ownership+domains+tags bootstrap (`catalog/`)
- [x] J: justfile final wiring + `scripts/validate.py` end-to-end acceptance check writing evidence to `docs/validation/VALIDATION.md`
- [x] K: Acceptance run on kind: seed → ingest → dbt build → tests → quality load → catalog sync → dashboards → record evidence
- [x] L: Final review pass: lint (tofu fmt/validate, ruff), README, cleanup

## Resume instructions per slice

Each slice has explicit instructions in `docs/validation/agent-briefs/<slice>.md`
(written before the agent launches). If a slice is `wip` with no agent running,
re-read its brief and continue from the repo state. Integration order for
Phase 2: G → H/I (parallel) → J → K → L.

## Log

* 2026-07-27: Phase 0 in progress — contracts written, tofu installed.
* 2026-07-27: Slices A–F launched as parallel Sonnet background agents (briefs in docs/validation/agent-briefs/).
* 2026-07-27: Slice F done — architecture.md, 2 mermaid diagrams, ADR 0001–0010, runbook, migration-azure, cost guidance (report: agent-reports/F-docs.md; diagrams hand-validated, not rendered).
* 2026-07-27: Slice D done — edu-cdc snapshot/stream/status, 55 tests + live wal2json protocol verification (report: agent-reports/D). Orchestrator added sis.dq_injected_defects to source-schema.sql contract + CDC allowlist (10 tables); tests green. Iceberg-side smoke pending cluster (slice K).
* 2026-07-27: Slice E done — dbt project 'education': 27 models (silver 10 / gold 16 / dq 1, gold contracts enforced), 10 bronze sources w/ freshness, 199 tests, 3 exposures, semantic model + 11 metrics; dbt deps+parse clean. dbt build deferred to slice K (Trino not yet up). Report: agent-reports/E-dbt.md.
* 2026-07-27: Slice B done — edu-datagen seed/tick/summary; live-verified on throwaway Postgres (seed --drop, tick x3): 264,506 attendance rows, defect ground truth 5,482 rows across all 6 classes matching sis.dq_injected_defects exactly. 43 tests + ruff clean. Report: agent-reports/B-datagen.md.
* 2026-07-27: Slice G done — edu-quality loader (dq.check_results/asset_freshness/run_summary), 22 tests + ruff clean, parsing verified against real dbt manifest; live Trino write deferred to slice K. Report: agent-reports/G-quality-loader.md.
* 2026-07-27: Slice H done — Superset bundle: 1 db, 16 datasets, 16 charts, 3 dashboards (37 YAML, all schema-validated + column-checked against dbt models); live import deferred to slice K. Report: agent-reports/H-superset.md.
* 2026-07-27: Slice A done — 15 Azure modules + envs/dev; tofu fmt clean; validate: 14 PASS + 2 via-env (configuration_aliases modules validated through envs/dev, which passes); no hard-coded secrets. tofu plan/apply UNTESTED (no Azure creds). Report: agent-reports/A-azure-opentofu.md.
* 2026-07-27: Slice I done — catalog/ uv project (openmetadata-ingestion 1.10.14.7): 4 recipes (postgres, trino+profiler, dbt, superset), bootstrap.py (domains/teams/tags/owners/PII), sync.sh; recipes parse via real MetadataWorkflow/ProfilerWorkflow builders; live sync deferred to slice K. Report: agent-reports/I-openmetadata.md.
* 2026-07-27: Slice C done — kind cluster edu-platform core profile green (7 deployments, 3 jobs), smoke checks passed (MinIO bucket, Lakekeeper warehouse, Trino SELECT 1, Superset UI, wal2json slot); 4.94 GiB limits. Catalog profile (OpenSearch+OM) blocked: host RAM contention from unrelated clusters + OM Flowable migration bug (root cause + remediation in agent-reports/C-local-k8s.md). Cluster left running.
* 2026-07-27: Slice J done — scripts/validate.py (12 acceptance checks), verified against live cluster pre-pipeline: 3 PASS / 7 expected-FAIL / 2 SKIP, no justfile drift. Report: agent-reports/J-validation.md.
* 2026-07-27: Slice K in progress — seed OK (264,506 attendance rows), CDC snapshot+stream OK (tick: 948 change rows landed w/ ops c/u), dbt build OK (PASS=219 WARN=7 ERROR=0), freshness OK, quality load OK (dq.* = real invocation only), Superset import OK (3 dashboards verified via API). Fixes en route: netshim DNS, pyiceberg 0.10, Trino OOM (MALLOC_ARENA_MAX+3328Mi), Superset bundle format, OM flowable-stamp job, opensearch startupProbe. Remaining: OM catalog-sync + final validate.
* 2026-07-27: Slice K COMPLETE — `just validate`: 12/12 PASS, 0 SKIP (incl. OpenMetadata catalogue + table/column lineage). Evidence: docs/validation/VALIDATION.md. Fixes during acceptance: OM flowable-stamp job + opensearch heap/startupProbe (catalog profile now boots), dbt description chomping (OM PATCH 400 root cause), datagen sample_students full columns (tick dup path), Superset assets import format, validate.py OM 1.10 endpoint shapes.
* 2026-07-27: Slice L done — scripts/om-token.sh helper, README finalized, ruff clean (datagen/cdc/quality), tofu validation green. PROJECT COMPLETE.

## Azure demo track (cloud-native deploy — separate from the local build above)

* 2026-07-31: Live streaming CDC on Azure UNBLOCKED. Infra engineer granted the
  access connector MI (`dbac-edu-dev-eus-01`) `Storage Blob Delegator` on storage
  account `stedudeveus01` (the account-level `generateUserDelegationKey` action UC
  needs to mint user-delegation SAS for managed-table writes; per-container
  Storage Blob Data Contributor can't authorize it). Unpaused continuous job
  `edu-sis-cdc` (id 511427796135708) → run 345384688098127 on classic VNet cluster
  → snapshot filled all 10 `lakehouse.bronze.*` tables (attendance 264,506;
  assessment_results 7,210; dq_injected_defects 5,482; enrollments 2,189; students
  1,230; etc.), all `_cdc_op='r'`. DQ defects surfaced into bronze (fidelity held).
  Verified the serverless SQL warehouse can now CREATE SCHEMA + CTAS + read managed
  tables (delegator works for it too).
* 2026-07-31: IaC fix committed `b9cfdbb` — the identity module keys role
  assignments by list index; the delegator had been inserted mid-list, which would
  destroy/recreate the Superset grants on next apply. Moved it to its own local
  concatenated LAST (stable keys: containers 0-4, Superset 5-6, delegator 7).
  Import target: `module.identity.azurerm_role_assignment.this["7"]`.
  NOTE: operator's `tofu import` rolled back (databricks provider had no host/token
  in the shell → data.databricks_spark_version read failed). Re-run with
  `env DATABRICKS_HOST=https://adb-...azuredatabricks.net DATABRICKS_TOKEN=(az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d --query accessToken -o tsv) tofu ... import` — STILL PENDING.
* 2026-07-31: dbt-databricks build on Azure — COMPLETE (analytics-engineer).
  Pinned `dbt-databricks==1.9.8` (dbt-core/dbt-trino unchanged); enabled
  env_var-based `databricks` profile output (`target: local` still default).
  Added 2 dispatched macros (`timestamp_tz_type`, `iso_day_of_week`) + reused
  dbt-core's built-in `dbt.type_string()`/`dbt.dateadd()`; fixed 26×
  `data_type: varchar` gold contract columns in `_marts.yml` via a
  `target.type`-conditional YAML anchor (Databricks rejects bare `VARCHAR` in
  contract DDL — `DATATYPE_MISSING_SIZE`). `dbt parse --target local`: PASS.
  `dbt build --target local` (live, kind cluster still up): PASS=219 WARN=7
  ERROR=0 — unchanged from baseline. `dbt build --target databricks` (live,
  warehouse e62e2fe023b9a49b): PASS=219 WARN=7 ERROR=0 SKIP=0 TOTAL=226, same
  7 by-design DQ-surfacing warnings as local. Live-verified `is_school_day`
  lands Mon-Fri on Databricks (not rotated) and gold row counts / dq defect
  summary reconcile against bronze. Evidence:
  docs/validation/VALIDATION-databricks.md. Nothing committed.
* 2026-07-31: Stream A (feat/ingestion-lakeflow-query) — GA Lakeflow Connect
  QUERY-BASED Postgres connector authored as the always-on edu-sis-cdc job's
  serverless replacement (iac-engineer). `infra/azure/envs/dev/lakeflow_ingestion.tf`:
  `databricks_connection` + serverless `databricks_pipeline` (10 sis.* tables,
  `updated_at`/`injected_at` cursor columns, `school_district_map` full-refresh
  pending a Stream B contract change) + a `databricks_job` periodic-trigger
  schedule, landing into a NEW `bronze_current` UC schema (added to
  `uc_schemas`). Network path: reused the ALREADY-BOOTSTRAPPED Postgres public
  endpoint + Azure-services firewall rule (`postgres_bootstrap_open=true`,
  already on in dev.tfvars) — serverless Private Link isn't GA for the
  Postgres connector yet (verified against live Databricks docs). Verified
  every HCL block against the ACTUAL installed provider schema
  (`tofu providers schema -json`, databricks v1.122.0), not just doc
  transcription. Bronze semantics: current-row-state (SCD_TYPE_1) lands
  separately from the CDC envelope; `transform/dbt/macros/bronze_source.sql`
  (new) + a `lakeflow_ingestion_mode` dbt var normalize both shapes for every
  `stg_sis__*.sql` model, no per-model logic duplicated. `platform-contract.md`
  updated with the documented exception. `edu_cdc_job.tf` kept PAUSED as the
  fallback (header comment updated). Verified: `tofu fmt -check -recursive` +
  `tofu validate` (envs/dev) both PASS; `dbt parse`/`dbt compile --target
  local` clean in both ingestion modes (27 models, 20 sources); `dbt parse
  --target databricks` clean. NOT verified (no Azure/Databricks creds in this
  sandbox): live `tofu apply`, actual pipeline connectivity, `dbt build
  --target databricks`, whether `primary_keys` needs to be set explicitly for
  foreign-connection ingestion. Full detail + apply/backfill/fallback sequence:
  docs/lakeflow-query-ingestion-runbook.md. Pushed to origin + devops as
  `feat/ingestion-lakeflow-query`; not merged to main.
* 2026-07-31: Stream B (`feat/datagen-profiles-interventions`, data-engineer)
  — believable datagen + intervention-impact showcase, per
  `docs/plans/phase-next.md`. Added `sis.interventions` (11th sis.* table,
  contract change: `platform/contracts/source-schema.sql` +
  `cdc-envelope.md`) and `sis.schools.school_profile`
  (thriving/steady/struggling/turnaround). New `datagen/src/edu_datagen/profiles.py`:
  deterministic profile assignment + intervention selection (struggling
  schools split into treated/turnaround vs. untreated/matched-control) +
  `school_time_effect` (profile bias + seasonality + school×month noise +
  gradual post-intervention ramp `1-exp(-t/4.5)`, wired into
  `attendance_row_for_day`/`gen_assessment_results`/`tick`). Updated every
  dependent: `ingestion/cdc/src/edu_cdc/constants.py` allowlist (10→11
  tables, tests updated), `transform/dbt` staging (`stg_sis__interventions`
  new, `stg_sis__schools` +school_profile, `sources.yml`), new
  `gold.mart_intervention_impact` to the frozen SHARED INTERFACE signature
  (13 cols, exact match), `catalog/bootstrap.py` descriptions. 60 datagen
  tests green (some new: `tests/test_profiles.py`) + 88 ingestion tests
  green, `ruff` clean. `dbt parse`/`dbt compile` clean on both `local`
  (Trino) and `databricks` targets (29 models, 226 tests, 11 sources — no
  live warehouse available in this environment, so `dbt build` is
  UNTESTED here). Data-story evidence (in-memory, no DB) in
  `docs/data-story-intervention-impact.md`. Regeneration:
  `cd datagen && uv run edu-datagen seed --seed 42 --scale 1.0 --start-year 2025 --drop`
  (not run against live Azure Postgres per Stream B constraints — needs the
  ingestion path). Report: PR body / final agent report.
* 2026-08-01: Streams A + B integrated on `integrate/data-pipeline` (off main).
  Reconciled the overlap so B's 11th table `interventions` flows through A's
  query-based path: `stg_sis__interventions` now uses the `bronze_source`
  macro; `interventions` added to the `bronze_current` source list and to
  `lakeflow_query_tables` (cursor `updated_at`) in `lakeflow_ingestion.tf`.
  `school_id` stays BIGINT end-to-end (the frozen phase-next.md signature's
  `string` was a doc typo; UI branches that stubbed `string` reconcile at their
  own integration). Next: validate (tofu + dbt parse/compile + tests) then the
  live data refresh (reseed → Lakeflow ingest → dbt build) to populate
  `gold.mart_intervention_impact`.
* 2026-08-06: Viz layer LIVE on Azure — all 4 bake-off frontends deployed,
  reachable, and usable (Superset, Lightdash, Briefer, dashapp; public FQDNs
  on the shared Container Apps env, each gated by its own login). Fixes this
  pass: Lightdash mandatory-S3 → MinIO+mc sidecars in lightdash-runtime
  (images ACR-mirrored via ARM importImage; ACR data plane is net-Denied);
  Azure PG `azure.extensions` += UUID-OSSP/CITEXT/LTREE/PGCRYPTO/PG_TRGM
  (knex migrations); applied the committed-but-unapplied Briefer TLS fix +
  ran the briefer-mig job (Succeeded, first ever); pinned
  lightdash/briefer/dashapp `*_ingress_external=true` + `dashapp_min_replicas=1`
  in dev.tfvars (apply had regressed ingress to internal / cold starts >60s);
  Superset admin 401 (state-rebuild password rotation) fixed via one-off
  `superset fab reset-password` job execution; restored the Lightdash
  semantic layer meta blocks into `_marts.yml` (dropped by the fd4b146
  integration; three-way merge vs 3a3bad3, dbt parse clean on both targets);
  Lightdash project `Education` deployed w/ warehouse creds + 17 charts /
  4 dashboards uploaded, live runQuery returns warehouse rows; Briefer
  workspace + login created. Known gaps unchanged: Lightdash DQ dashboard
  (rpt_dq_* deferred), mart_student_participation metric-name clashes.
  Evidence: docs/validation/viz-layer-azure-live.md.
* 2026-08-06 (demo-readiness phase, in progress): Lightdash named PRODUCTION
  CANDIDATE; dashapp RETIRED (Container App destroyed, module unwired, README
  note). Briefer datasource bug FIXED: native databrickssql datasource created
  via API against dbsql warehouse, ping -> online. New
  docs/analytics-catalog.md governs metrics/dashboards/personas/real-time.
  Access model LIVE + PROVEN: account groups (edu-admins/-district-supervisors/
  -principals/-public) + 3 demo SPs (KV-stored OAuth secrets); catalog grants
  tightened (account-users blanket grant REMOVED); public persona denied on
  gold/dq, staff personas scoped. LAKEBASE MIGRATION: project edu-sis-dev
  (PG17, autoscaling 0.5-2CU) + CDF feed sis -> lakehouse.bronze_lb ARMED via
  tofu (databricks_postgres_cdf_config; database resource id is
  databricks-postgres w/ hyphens); psql connectivity via
  /api/2.0/postgres/credentials proven; scripts/lakebase-datagen.sh +
  just lakebase-seed/tick wrappers; bronze_source() gained mode lakebase_cdf;
  legacy ingestion DESTROYED (lakeflow pipeline+job+connection, edu-cdc
  notebook+job) with stub headers left in envs/dev. Contract updated
  (platform-contract.md CURRENT section; source-schema.sql: denomination,
  intervention_name, description NOT NULL). In flight: datagen T&T overhaul
  (real schools/districts, gender effects, named interventions, local verify)
  and dbt P3b (gender/rankings/watchlist marts, UC row filters, pub views,
  rt_* CDF views, new Lightdash dashboard suite).
* 2026-08-06: DEMO-READY. Full pipeline live on the new architecture:
  Lakebase (75 real T&T schools, 20,030 students, 4.36M attendance) -> CDF
  (~15s, all 11 lb_*_history tables) -> dbt on Databricks mode=lakebase_cdf
  (PASS=377 WARN=7 ERROR=0) -> Lightdash (10 dashboards / 76 charts,
  production candidate) + Briefer (databrickssql datasource online) +
  Superset (reference). Access model PROVEN four ways (admin 8 districts /
  supervisor Victoria-only / principal QRC-only / public pub-only);
  real-time PROVEN (tick -> live view < 1 min). Fixes found live: post_hook
  string-form for {{ this }}, on-run-start access_scope shell, pub as
  TABLES (view RLS cascade), rt keyed to latest school day, CDF config
  recreate after --drop reseed. Deliverables: docs/analytics-catalog.md,
  docs/system-overview.md (mermaid), docs/demo/deck.{md,html},
  docs/validation/{access-model,demo-readiness,datagen-tt-overhaul}.md.
  Pushed to origin+devops @ 8f9d56b.
* 2026-08-06: Unused-compute sweep (all via tofu): Azure Cache for Redis
  DESTROYED (never used — REDIS_PASSWORD was never wired, Superset runs
  SimpleCache; cache+PE+diagnostics+redis DNS zone removed, superset module
  redis_host now defaults ""); edu-sis-seed job + notebook DESTROYED (last
  classic job compute; seeding is now wire-protocol via just lakebase-seed);
  vendor "Serverless Starter Warehouse" imported into state then destroyed
  via tofu. Old CDC runner CONFIRMED gone (workspace now: 0 jobs, 0 live
  clusters, 0 pipelines; only dbsql-edu-dev-eus-01 serverless warehouse,
  auto-stop). Lakebase CDF config imported into state (+ lifecycle
  ignore_changes[parent] so imports do not plan a feed-recycling replace);
  full untargeted plan now converges. NEW docs/lakebase-runbook.md: how to
  view Lakebase (workspace app, SQL/Tables editors, CDF tab), query
  bronze_lb instead, psql credential minting, wal2delta status SQL, gotchas.
* 2026-08-06 (bug-squash + geo phase): LIGHTDASH RENDER FIX — chart YAMLs
  used the doubled {model}_{column}_{metricKey} id convention vs the live
  {model}_{metricKey}; mapped 36 dangling ids against the live explores
  (761 fields) and verified BY EXECUTION: 38/38 charts across all 10
  dashboards run. BRIEFER RETIRED via tofu (23 destroys — content has no
  IaC surface, upstream #55). DATABRICKS AI/BI MIRRORS: 10 Lakeview
  dashboards as databricks_dashboard resources (viewer credentials → UC RLS
  per viewer; staff-persona CAN_READ), all 38 dataset SQLs verified by
  execution (1 Spark analyzer edge fixed: no dim join + group by + scalar
  subquery on row-filtered marts). GEO LAYER: contract + datagen coords
  (75 schools town-level, student homes mixture-sampled), Lakebase reseeded,
  CDF recovered via truncate+resnapshot+collision-suffix swap (runbook
  updated with the full procedure), dbt build PASS=420 ERROR=0 incl.
  mart_student_school_distance / mart_school_coverage / H3 k-suppressed
  mart_geo_coverage_cells / greedy mart_proposed_school_sites; School
  Access Map dashboard (3 symbol maps) live, 8/8 datasets verified. PII
  PROVEN: 0 home-coord columns in gold/pub; k-floor=5; supervisor persona
  sees exactly 1 district in geo marts. 4,097 students (26%) beyond 3 km of
  any school; 5 proposed sites all >=3.67 km from existing schools.
  Evidence: docs/validation/geo-layer.md.
* 2026-08-10 (admissions domain + Lakebase-canonical consolidation): PII
  HYGIENE FIRST — priv/ (real T&T parent-portal exports: schools 639 rows,
  parent_portal 111,978 rows x 171 cols, ~110 cols redacted-at-export but
  real DOB/home-address/precise-geo present) gitignored, jj-untracked, and
  purged from all local git objects; never pushed. LANDING ZONE:
  ingestion/admissions `adm-load` replicates the exports into Lakebase PG
  schema `admissions` with pandas-inferred DDL (all-NULL redacted cols ->
  text; 34 dirty DOBs — 31 invalid dates + 3 five-digit years — land as
  text per bronze fidelity), PK + REPLICA IDENTITY FULL, TRUNCATE+COPY
  idempotency; VERIFIED LIVE 2x: 639 + 111,978 rows, relreplident='f',
  contract: platform/contracts/admissions-landing.md. CDF: bronze_adm UC
  schema + gated databricks_postgres_cdf_config "admissions" authored
  (separate schema — lb_<table>_history names collide across PG schemas);
  OPERATOR ACTION REQUIRED: targeted apply saved (creates bronze_adm,
  destroys empty bronze/bronze_current), then flip
  lakebase_enable_admissions_cdf=true + apply, then full apply executes the
  legacy destroys (postgres-flexible server, ACR, lightdash/viz remains,
  edu secret scope — enumerated in the chore(legacy) commit). DBT:
  admissions bronze->silver->gold with EVERY column described (205 source
  cols), stg_adm__* CDF-resolve + entity dedupe, PII-free-by-construction
  dim_child (birth_year/age_band only)/dim_guardian, fct_application,
  agg_admissions_school_year; +persist_docs pushes descriptions to UC
  (column lineage auto-captured). PII GUARD: seeds/pii_registry.csv +
  on-run-end assert_no_pii_leaks() FAILS any build that lands a
  registry-named column in gold/pub (information_schema check, catches
  models with no yml; narrow grandfathered allowlist for synthetic-SIS
  dim_student/mart_student_watchlist); just pii-leak-demo = deliberate
  accident simulation. LEGACY REMOVED (ADR-0011): infra/local kind stack,
  ingestion/cdc, catalog/OpenMetadata, reporting/{superset,lightdash,
  briefer,dashapp}, azure modules {postgres-flexible,redis,superset|
  briefer|dashapp|lightdash-runtime}, trino dbt target + cross_db
  dispatch + target.type guards (rt/geo models now always-on), legacy
  bronze/bronze_current sources, stale justfile targets/scripts/.env.example;
  quality loader Databricks-only. VCS now jj (colocated); commit series:
  hygiene -> loader+CDF -> legacy(local) -> dbt -> legacy(tf/reporting).
