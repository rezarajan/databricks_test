# Operations runbook

Operational procedures for the current platform: Lakebase Postgres as the
canonical database source, Databricks/Unity Catalog for everything
downstream, no local parity stack (ADR-0011). Commands below are the `just`
targets defined in the root `justfile` (thin wrappers — see `justfile` for
the exact underlying command each one runs); this runbook does not
duplicate their implementation, only when/why to run them and how to
recover from failure. Endpoints referenced below are the canonical ones in
`platform/contracts/platform-contract.md` — treat that file as
authoritative if this document and it ever disagree.

Command output shown here is illustrative of *what a command does*, not a
transcript of an actual run — always check the real output of the command
you run; do not assume this document reflects current on-disk/live state.

## 1. Prerequisites

```sh
just bootstrap
```

Verifies `just`, `uv`, `tofu`, `az` (Azure CLI — needed to mint Lakebase
OAuth database credentials and to run `tofu` against Azure), and `jj`
(the repo is jj-managed, colocated with git) are present, prints install
hints for anything missing, and creates `.env` from `.env.example` if
absent (`scripts/bootstrap.sh`).

## 2. Seed and advance the SIS domain (Lakebase)

```sh
just lakebase-seed --seed 42 --drop        # (re)seed the sis schema
just lakebase-seed --seed 7 --scale 2.0    # different seed / larger scale, no drop
just lakebase-tick --seed 42               # advance the simulation by one school day
just lakebase-tick --seed 42 --days 3      # advance by several days at once
```

`scripts/lakebase-datagen.sh` mints a one-hour OAuth database credential
(`az account get-access-token` + `/api/2.0/postgres/credentials`), exports
the `SIS_PG_*` env vars, and execs `edu-datagen seed`/`tick`
(`datagen/`). Seeding writes the full district/school/student/enrollment/
class/attendance/assessment/intervention history plus the documented DQ
defect classes (`platform/contracts/source-schema.sql`) directly into
Lakebase schema `sis` over the Postgres wire protocol — no separate
ingestion step. Once the `sis` CDF config is enabled
(`lakebase_enable_cdf = true` in `infra/azure/envs/dev/dev.tfvars`), the
change feed picks up every write within ~15 s.

```sh
cd datagen && uv run edu-datagen summary
```

prints row counts per table and defect counts — a fast local sanity check
of the DB state.

## 3. Load the admissions domain (Lakebase)

```sh
just admissions-load                  # load the newest priv/schools_*.csv + priv/parent_portal_*.csv
just admissions-load --dry-run        # print pandas-inferred DDL only, no credentials needed
```

`scripts/lakebase-admissions-load.sh` mints the same kind of OAuth
credential and execs `ingestion/admissions`' `adm-load`, which infers DDL
from the CSV exports (int64→`bigint`, fully-NULL redacted columns→`text`,
etc. — see `platform/contracts/admissions-landing.md`) and reloads via
`TRUNCATE`+`COPY` (idempotent; never `DROP`/`CREATE`, so a live CDF feed
sees ordinary changes instead of needing a re-snapshot). `priv/` holds real
PII and is gitignored — never commit it, never pass paths outside `priv/`.

### Bootstrapping the admissions CDF feed for the first time

The `admissions` PG schema and its `bronze_adm` CDF feed do not exist until
you deliberately create them, in this order (CDF is schema-scoped — it has
nothing to bind to until the schema and its data exist):

1. `just azure-apply` with `lakebase_enable_admissions_cdf = false` (the
   default) — this is the apply that creates the `bronze_adm` UC schema
   (via `uc_schemas`) but does **not** start the feed yet.
2. `just admissions-load` — populates Lakebase schema `admissions` with at
   least one row per table (CDF skips empty/absent tables).
3. Flip `lakebase_enable_admissions_cdf = true` in
   `infra/azure/envs/dev/dev.tfvars`.
4. `just azure-apply` again — this creates
   `databricks_postgres_cdf_config.admissions`, which starts the feed
   against the now-populated schema.

Applying step 4 before step 2 is harmless (the config plans clean; the
feed just shows nothing until the first load), but doing it in this order
avoids a config that appears "STREAMING" over zero tables and prevents any
confusion about whether the feed or the load is the missing piece. The
same four-step shape (create schema → load data → flip the feed's enable
var → apply) is exactly what `lakebase_enable_cdf` did for the `sis`
schema originally.

## 4. Build dbt models and run tests

```sh
just dbt-build             # silver + gold + pub + dq + rt models, tests inline with build
just test                  # tests only, no rebuild
```

Runs against the `databricks` target (`dbt-databricks`, serverless SQL
warehouse, catalog `lakehouse`) as defined in `transform/dbt/profiles.yml`
— there is no other target. Silver models resolve CDF state (latest row
per source PK via `bronze_source()`) and add validity flags; gold models
are `contract: enforced` dimensional/fact/aggregate/metric-mart tables.
Expect **warn**-severity test failures on seeded SIS DQ data and on real
admissions data-quality issues (e.g. malformed DOBs) — those are the
intended detection signal (ADR-0010), not build breakage. **Error**-severity
failures indicate a real transformation bug and should block downstream
steps. An `on-run-end` PII guard also runs on every build/test invocation
and **fails the run** (not just warns) if a `pii_registry.csv`-listed
column reaches `gold`/`pub`.

```sh
just pii-leak-demo
```

Builds `mart_pii_leak_demo` with `enable_pii_leak_demo: true` — a model
that deliberately selects a registry-listed PII column into a gold-schema
table. The `dbt build` is expected to **fail**: this is a standing
regression test proving the PII guard actually trips, not a smoke test
that should pass.

## 5. Persist quality results

```sh
just quality
```

Parses `transform/dbt/target/run_results.json` and `manifest.json` from
the most recent `dbt build`/`dbt test` invocation and writes
`dq.check_results` / `dq.asset_freshness` via the Databricks SQL warehouse
(`quality/`, `edu-quality load`). Run this after every `dbt build`/`test`
— skipping it means the Data Quality Lakeview dashboard shows stale (or
no) quality state, even though the dbt run itself succeeded.

## 6. Azure (OpenTofu)

```sh
just azure-validate                 # tofu fmt/validate across every module + env, no cloud creds needed
just azure-plan   [env="dev"]       # cd infra/azure/envs/<env> && tofu init && tofu plan
just azure-apply  [env="dev"]       # ... && tofu apply
just azure-destroy [env="dev"]      # ... && tofu destroy — irreversible; review the plan's destroy list first
```

`env` defaults to `dev`; `infra/azure/envs/dev` is the only environment
composed today. `azure-validate` (`scripts/tofu-validate.sh`) is safe to
run without Azure credentials and is the right first check after any
`infra/azure/` change; `plan`/`apply`/`destroy` need a live `az login`
session and reach the real Azure/Databricks control planes.

## 7. Common failures and recovery

### `--drop` reseed wedges the Lakebase CDF feed

Symptom: after `just lakebase-seed --drop`, the `sis` CDF feed either stops
advancing or double-counts rows.

Recovery: this is a known Lakebase interaction (the `wal2delta` extension
keeps per-table-OID state; a `--drop` reseed creates new OIDs but reuses
the same primary keys) with a proven, exact recovery procedure — see
`docs/lakebase-runbook.md` §5 for the full delete-config /
truncate-history / recreate-config / collision-suffix-rename / re-import
sequence. Do not attempt to "fix" this by re-running `lakebase-seed`
again; the procedure operates on the CDF config and the `bronze_lb`
history tables directly.

### Admissions load fails or lands unexpected types

Symptom: `just admissions-load` errors, or a landed column's type doesn't
match expectations (e.g. a column that should be numeric lands as `text`).

Recovery:

1. Run with `--dry-run` first — it prints the pandas-inferred DDL without
   needing credentials, so you can see exactly what will land before it
   does.
2. A column landing as `text` when you expected a native type is usually
   correct, not a bug: any column that is **entirely NULL** in the current
   export (the redacted PII block) or that doesn't cleanly parse as one
   type across all rows lands as `text` by design
   (`platform/contracts/admissions-landing.md`) — this is bronze fidelity,
   not a defect to fix at load time.
3. If the loader errors outright, check that `priv/schools_*.csv` and
   `priv/parent_portal_*.csv` actually exist and are not empty — the
   script globs for the newest matching file and fails loudly if none is
   found.
4. Never fix a real data problem (a dirty DOB, an invalid rank) by editing
   the CSV or the landing DDL — those defects are expected to surface as
   `try_cast`/test failures in silver, per bronze fidelity.

### Failed dbt tests (triage)

1. Check severity first: `transform/dbt/target/run_results.json` (or the
   `dbt test`/`dbt build` console output) distinguishes `warn` from
   `error`. A `warn` on a test named for an injected SIS defect class
   (invalid status, orphaned FK, duplicate, missing identifier,
   late-arriving, district mismatch) or for a known admissions data
   fidelity issue (malformed DOB, non-boolean `applications_active`) is
   expected — that is the DQ-surfacing behavior working as designed
   (ADR-0010), not a bug.
2. For an `error`-severity failure: run the failing test in isolation
   (`dbt test --select <test_name>`) and inspect its compiled SQL under
   `target/compiled/` to see exactly which rows fail.
3. For SIS-domain failures, compare against `stg_sis__dq_injected_defects`
   to check whether a failure count matches the datagen ground truth — a
   mismatch there points at a transformation bug, not a source data issue.
4. Re-run `just quality` after fixing anything, so the persisted
   `dq.check_results` state reflects the corrected run — a fix in dbt
   models does not retroactively update previously persisted quality
   results.

### PII guard trips on a real (non-demo) build

Symptom: a `dbt build` fails with an `assert_no_pii_leaks()` error that
isn't `just pii-leak-demo`.

Recovery:

1. Read the failure — it names the offending `gold`/`pub` model and
   column. Remove that column from the model's `SELECT` (or exclude it
   from `*` if the model over-selects).
2. If the column genuinely needs to reach gold in de-identified form (e.g.
   birth year instead of DOB), derive a non-PII version
   (`dim_child.birth_year`/`age_band` is the existing example) rather than
   adding the raw column to the allowlist.
3. Only add to the narrow grandfathered allowlist in
   `macros/pii_guard.sql` if a model has a documented, reviewed reason a
   registry column must pass through (this exists today for two SIS
   models with a `meta`-level exception, not admissions).

### Databricks job (`edu-dbt-build`) run fails

Symptom: the scheduled `databricks_job.dbt_build` run shows a failed task
in the Jobs UI.

Recovery: reproduce locally first — `cd transform/dbt && uv run dbt build
--target databricks` from a machine with a valid Databricks auth profile
reproduces the same command the job runs (the job's dbt task auto-generates
its own `profiles.yml` targeting `warehouse_id`, so don't pass `--target`
inside the job itself — see the comment in `dbt_job.tf` for the exact
target-name pitfall already hit once). Most failures are the same dbt test/
model issues covered above; a job-specific failure (git checkout, cluster
provisioning) shows up before the `dbt_task` step even starts and points at
`git_source`/`environment` config in `dbt_job.tf`, not the dbt project.

## 8. Backup / restore pointers

There is no backup schedule configured in this repo. The practical
recovery model actually exercised here is **re-derive, don't restore**:

* **SIS domain**: `datagen` is deterministic given `--seed`; a lost/
  corrupted `sis` schema is recovered by `just lakebase-seed --drop`
  (same seed reproduces the same data) followed by the CDF recovery
  procedure in `docs/lakebase-runbook.md` §5 if the feed needs to be
  re-synced.
* **Admissions domain**: the landing zone is a replica of `priv/` exports,
  which are the actual source of truth (kept outside git). A lost
  `admissions` schema is recovered by re-running `just admissions-load`
  against the same export files.
* **Lakebase project/branch**: the `main` branch is created with
  `is_protected = true, no_expiry = true` (`lakebase.tf`) and `tofu
  destroy` does not implicitly delete it outside of destroying the whole
  project; beyond that, this repo does not configure or exercise
  Lakebase's own point-in-time-recovery/branching primitives — treat that
  as an unverified pointer to the Lakebase/Neon docs, not a proven
  procedure.
* **Gold/silver/dq/pub**: entirely dbt-derived from bronze; recovery is
  `just dbt-build` against a healthy bronze, never a restore of gold
  itself.
* **Dashboards**: `reporting/databricks/*.serialized.json` is the source
  of truth in git; `tofu apply` re-creates any deleted
  `databricks_dashboard` resource from the committed JSON.

## 9. State recovery (OpenTofu)

The dev environment defaults to local OpenTofu state (no remote backend
configured) so the module tree is usable before any state-storage
bootstrap; production use should configure the `azurerm` backend via
`infra/azure/envs/dev/backend.hcl` (copy from `backend.hcl.example`, fill
in the state storage account/container/key, then
`tofu init -backend-config=backend.hcl -migrate-state` to move existing
local state into the remote backend). If state is lost or corrupted with
real infrastructure already provisioned, recovery is `tofu import` of each
resource by its Azure/Databricks resource ID back into a fresh state file
— tedious but bounded, since every resource address is known from the
module source.

**Key rotation pointers**: secrets follow Key Vault + managed identity
wherever a module supports it; Lakebase database credentials are never
long-lived (one-hour OAuth tokens minted per connection via
`/api/2.0/postgres/credentials` — there is no static password to rotate on
the database side). Exact per-service rotation runbooks depend on infra
module details not yet finalized in `infra/azure/` — treat this section as
a pointer to where rotation must be wired (Key Vault as the single secret
source per module), not a verified step-by-step procedure.
