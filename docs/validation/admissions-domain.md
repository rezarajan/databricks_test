# Validation evidence — admissions domain on Lakebase (2026-08-10)

Scope: real parent-portal exports (`priv/`, gitignored) → Lakebase landing
zone → CDF → dbt bronze→silver→gold with full column documentation,
UC lineage, and the build-time PII guard; plus the Lakebase-canonical
legacy removal (ADR-0011).

## 1. PII hygiene (verified)

* `priv/` added to `.gitignore`; `jj file untrack` removed the
  auto-snapshotted schools CSV from the working copy.
* All git history scanned (`git log --all -- priv/`): the only two
  objects that ever held priv content were local jj working-copy
  snapshots (`refs/jj/keep/*`, never pushed — confirmed against
  `git ls-remote`). Both refs deleted, `git gc --prune=now` run,
  re-scan clean: **zero priv objects anywhere in the local or remote
  repository**.

## 2. Landing zone (verified live, twice)

`just admissions-load` against `edu-sis-dev` (databricks_postgres /
schema `admissions`), OAuth credential minted via
`/api/2.0/postgres/credentials`:

```
loaded admissions.schools:       639     rows (pk=id,              replica identity full)
loaded admissions.parent_portal: 111,978 rows (pk=applications_id, replica identity full)
```

* Second run identical (TRUNCATE+COPY idempotency) — no duplicates.
* Catalog inspection: both tables `relreplident = 'f'` (FULL) with
  primary keys `schools_pkey` / `parent_portal_pkey` — CDF-ready.
* parent_portal type histogram (pandas-inferred DDL): 157 `text`
  (incl. the ~110 redacted-at-export all-NULL PII columns, kept as text
  for schema parity per platform/contracts/admissions-landing.md),
  9 `timestamp`, 2 `bigint`, 2 `boolean`, 1 `double precision`.
* Deliberately preserved source defects (bronze fidelity, ADR-0010):
  `children_date_of_birth` stays text — 34 real dirty values
  (31 calendar-invalid dates, 3 five-digit years); silver `try_cast`s
  and a warn-severity test documents the gap.

## 3. dbt on the live warehouse (verified)

`dbt build --exclude "stg_adm__*+" "source:bronze_adm+"` (admissions
models excluded only because the CDF feed is not yet armed — see §5),
Databricks-only project (Trino target removed), warehouse
`dbsql-edu-dev-eus-01`:

```
Done. PASS=427 WARN=7 ERROR=0 SKIP=0 TOTAL=434   (3m 37s)
```

* The 7 warns are the documented injected-defect expectations of the
  synthetic SIS domain (unchanged).
* Proves post-refactor: inlined cross_db macros, always-on rt/geo
  models, RLS row-filter hooks without target guards, the
  `pii_registry` seed, and the **on-run-end `assert_no_pii_leaks()`
  guard executing green** inside a real build.
* `+persist_docs` active: dbt column descriptions now land as UC column
  comments; UC captures table+column lineage as the warehouse executes
  the models (inspect: Catalog Explorer → lakehouse → lineage tab).

## 4. dbt static validation (verified)

`dbt parse` green with the databricks adapter as sole/default target, in
all invocation shapes: plain, `--vars '{enable_pii_leak_demo: true}'`,
and the scheduled job's legacy `--vars '{lakeflow_ingestion_mode:
lakebase_cdf}'` (tolerated, unused). 56 models / 530 tests / 16 sources
(bronze_lb + bronze_adm + quality only) / 12 exposures. Every admissions
column (205 source columns + all staging/mart columns) carries a
description; sensitive columns carry `meta: {pii: true, ...}`.

## 5. CDF armed + full materialization (verified live, 2026-08-10)

1. **CDF armed** (operator-approved applies): `bronze_adm` UC schema +
   `databricks_postgres_cdf_config.admissions` created; empty legacy
   `bronze_current` destroyed; `lakehouse.bronze` (10 retired edu-cdc
   tables) dropped via `DROP SCHEMA ... CASCADE` then reconciled.
   Post-arm race observed and documented: `admissions.schools` initially
   `SKIPPED` ("Lakebase CDF is not configured for schema: admissions")
   while `parent_portal` streamed — a same-second registration race; a
   single no-op UPDATE re-triggered registration → `STREAMING`. Both
   `lb_schools_history` and `lb_parent_portal_history` present in
   `bronze_adm`.
2. **Workflow run** (`edu-dbt-build`, run 546266260465114, triggered via
   jobs API from the pushed mirror branch):
   `Done. PASS=573 WARN=19 ERROR=0 SKIP=0 TOTAL=604` in 2m30s — all
   5 `stg_adm__*` + 5 admissions gold models built. The 19 warns are the
   documented source defects: 7 synthetic-SIS injected defects + 12
   real-data admissions defects (all geodata timestamps NULL,
   `applications.school_level` ~101k/112k NULL, `children.household`
   ~24k/27k NULL, `guardians.nationality` ~10.7k/25.7k NULL, 16 schools
   without coordinates) — surfaced by the first live builds and
   converted to warn-severity with counts recorded in the column
   descriptions (bronze fidelity: defects surface, never silently fixed).
3. **Accident guard proven live** (`just pii-leak-demo`): the deliberate
   leak model built into gold, then `assert_no_pii_leaks()` FAILED the
   build naming `gold.mart_pii_leak_demo.date_of_birth` AND quarantined
   (dropped) the offending table — verified `TABLE_DOES_NOT_EXIST`
   afterwards. First demo run exposed that report-without-drop left the
   leak queryable; the guard now drops offenders before raising.

## 5a. Legacy destroys executed (verified, 2026-08-10)

Full `tofu apply` (operator-run) completed in two passes — the first hit
`Microsoft.Authorization/roleAssignments/delete` 403s (Contributor
cannot manage role assignments; resolved by a temporary RBAC-admin grant)
plus two transient provider crashes; `just azure-apply` was also fixed to
pass `-var-file=dev.tfvars` (tofu does not auto-load it, which had
orphaned an import block), and the now-consumerless `postgres`/`acr`
private DNS zones were pruned from the network module.

End state verified: `tofu plan` reports **No changes**; `az resource
list` shows exactly the 22 live-stack resources (workspace + access
connector + 2 workspace-managed NPIP intent policies, VNet/NSGs/PEs+NICs,
3 consumed DNS zones + links, storage, key vault, log analytics); zero
orphaned role assignments at RG scope. Destroyed: Postgres Flexible
Server tree, ACR, Container Apps environment, Lightdash app + secrets,
superset identity + grants, `edu` secret scope, postgres/acr DNS zones.

## 6. VCS (jj)

Commit series on bookmark `feat/admissions-domain` (colocated jj/git):
hygiene → loader+CDF config → legacy(local stack) → dbt domain+guard →
legacy(tf/reporting) → docs+evidence. `integrate/viz-layer` is NOT
fast-forwarded/pushed yet: the scheduled 03:15 job builds that branch
from the GitHub mirror, and the push should land only after step 5.1–5.2
verify green (the dbt code itself tolerates the old job invocation, so
push order is safe either way).
