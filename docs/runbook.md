# Operations runbook

Operational procedures for the local kind-based stack and pointers for the
Azure deployment. Commands below are the `just` targets defined in the root
`justfile` (thin wrappers — see `justfile` for the exact underlying command
each one runs); this runbook does not duplicate their implementation, only
when/why to run them and how to recover from failure. Endpoints referenced
below are the canonical ones in `platform/contracts/platform-contract.md` —
treat that file as authoritative if this document and it ever disagree.

Command output shown here is illustrative of *what a command does*, not a
transcript of an actual run — always check the real output of the command
you run; do not assume this document reflects current on-disk state.

## 1. Prerequisites

```sh
just bootstrap
```

Verifies docker, kind, kubectl, helm, just, uv, and OpenTofu are present
(`~/.local/bin/tofu` per `TASK_PROGRESS.md`), prints install hints for
anything missing, and creates `.env` from `.env.example` if absent. Local
dev credentials live in `.env` (gitignored) and in k8s Secrets — never
hard-coded; `.env.example` documents every variable.

## 2. Start / stop / reset the local platform

**Start (idempotent):**

```sh
just local-up
```

Creates the kind cluster `edu-platform` if it does not already exist,
builds and loads the local Superset image, applies the `profiles/core`
kustomize overlay, and waits on readiness of each component. Add
`--with-catalog` (via the underlying script; see `scripts/local-up.sh`) to
also apply `profiles/catalog` (OpenMetadata + OpenSearch) — this is a
separate, heavier overlay because of the ~8 GiB local RAM budget (see
ADR-0004); bring it up only when you need catalogue/lineage validation.

**Check status / get endpoints:**

```sh
just endpoints
```

Prints the endpoint table (MinIO, Lakekeeper, Trino, Postgres-source,
Superset, OpenMetadata) and each service's readiness state.

**Stop / reset:**

```sh
just local-down
```

Deletes the `edu-platform` kind cluster. This is destructive — all PVC
state (Postgres data, MinIO objects, Iceberg tables) is lost; there is no
local persistence outside the cluster's lifetime by design (this is a
disposable dev/demo environment, not a backed-up system). To reset just the
data without touching cluster wiring, prefer re-running `just seed --drop`
over a full `local-down`/`local-up` cycle.

## 3. Seed and advance data

```sh
just seed                 # default seed=42, scale=1.0
just seed -- --seed 7 --scale 2.0 --drop   # example: different seed, larger scale, drop+recreate schema
just tick                 # advance the simulation by one day
just tick -- --days 3     # advance by several days at once
```

`edu-datagen seed` executes `platform/contracts/source-schema.sql` against
the Postgres source (env `SIS_PG_HOST/PORT/USER/PASSWORD/DATABASE`,
defaults `localhost:5433/sis/sis_dev_password/sis`), generates the
district/school/student/enrollment/class/attendance/assessment history, and
injects the documented DQ defect classes into
`sis.dq_injected_defects` (see `platform/contracts/source-schema.sql`
and the datagen agent brief for exact defect types/counts). `edu-datagen
tick` is the incremental "day" step used to demonstrate CDC on already-seeded
data — re-runnable, deterministic given DB state + seed.

```sh
cd datagen && uv run edu-datagen summary
```

prints row counts per table and defect counts — the fastest sanity check
that seeding worked before running ingestion.

## 4. Ingest (CDC)

```sh
just ingest
```

Runs `edu-cdc snapshot` (initial bulk load of all 9 allow-listed `sis.*`
tables into `bronze.*`, creating the `edu_cdc` logical replication slot
first) followed by `edu-cdc stream --once` (drains outstanding WAL changes
into bronze, then exits once idle). Run this after every `just seed` (first
time) and after every `just tick` (to land the new day's changes).

```sh
cd ingestion/cdc && uv run edu-cdc status
```

Reports per-table bronze row counts by `_cdc_op`, max LSN, and replication
slot lag — use this to confirm ingestion actually landed rows before
debugging further downstream.

## 5. Build dbt models and run tests

```sh
just dbt-build             # silver + gold models + tests inline with build
just test                  # tests only, no rebuild
```

Runs against the `local` target (`dbt-trino`, host `localhost:8080`,
catalog `lakehouse`) as defined in `transform/dbt/profiles.yml`. Silver
models resolve CDC state (latest row per source PK) and add validity
flags; gold models are `contract: enforced` dimensional/fact/aggregate/
metric-mart tables. Expect **warn**-severity test failures on seeded DQ
data — those are the intended detection signal (see ADR-0010), not build
breakage. **Error**-severity failures indicate a real transformation bug
and should block downstream steps.

## 6. Persist quality results

```sh
just quality
```

Parses `transform/dbt/target/run_results.json` and `manifest.json` from
the most recent `dbt build`/`dbt test` invocation and writes
`dq.check_results` / `dq.asset_freshness` via Trino. Run this after every
`dbt build`/`test` — skipping it means the catalogue and the Data Quality
Superset dashboard show stale (or no) quality state, even though the dbt
run itself succeeded.

## 7. Superset and catalogue sync

```sh
just superset-init   # import DB connection, datasets, dashboards
just catalog-sync    # OpenMetadata: assets, lineage, ownership, DQ state
```

`superset-init` is expected to be safely re-runnable (assets are
upserted, not duplicated, by their dbt-derived/stable identifiers — see
`reporting/superset/` for the actual import mechanism once built).
`catalog-sync` requires the `profiles/catalog` overlay to be applied
(`just local-up` with `--with-catalog`, or applied separately) and runs
OpenMetadata ingestion recipes for the Postgres source, the Trino/
lakehouse catalog, dbt artifacts (descriptions/lineage/tests), and
Superset.

## 8. End-to-end validation

```sh
just validate
```

Runs the acceptance script (`scripts/validate.py`) covering the full path
(seed → ingest → dbt build → tests → quality load → catalogue sync →
dashboards) and writes evidence to `docs/validation/VALIDATION.md`. Use
this as the definitive "is the platform actually working" check rather than
inspecting individual components.

## 9. Common failures and recovery

### Pod OOM-killed (MinIO / Trino / OpenMetadata / Superset)

Symptom: `kubectl get pods -n data-platform` shows `OOMKilled` or repeated
`CrashLoopBackOff`; `kubectl describe pod <pod>` confirms
`Reason: OOMKilled`.

Recovery:

1. `kubectl top pods -n data-platform` (requires metrics-server; if
   unavailable, check `kubectl describe node` for allocatable memory)
   to see actual usage vs. the component's configured limit.
2. If the `profiles/catalog` overlay is applied alongside `profiles/core`
   on an 8 GiB host, that is the most likely cause (OpenMetadata +
   OpenSearch are the heaviest pair) — bring the catalog profile down
   (`kubectl delete -k infra/local/k8s/profiles/catalog` or equivalent)
   while working on the core data path, and only bring it up when
   actively validating catalogue/lineage.
3. If a single component is consistently over its documented budget (see
   the per-component limits in the Slice C brief / `infra/local/k8s/`
   manifests), that is a manifest bug, not transient — file it rather than
   silently raising the limit past the total cluster budget.
4. Trino specifically: JVM heap is capped below the pod memory limit
   (heap ≤1400m against a 1.75Gi limit) intentionally, to leave room for
   off-heap/native memory — do not raise the JVM heap flag without also
   raising the pod limit.

### Replication slot lag / growth (CDC)

Symptom: `edu-cdc status` shows growing slot lag, or Postgres disk usage
climbs unexpectedly (WAL retained because a logical slot has an
unconsumed backlog).

Recovery:

1. Confirm the CDC service is actually running/being invoked
   (`just ingest`, or `edu-cdc stream --once` directly) — lag grows
   whenever the slot exists but nothing consumes it.
2. If lag is due to a long pause (e.g. the environment was stopped for a
   while), simply run `just ingest` again — `stream --once` drains
   whatever has accumulated and exits cleanly.
3. If WAL retention has already caused disk pressure on
   `postgres-source`, and catching up is not viable, the documented
   recovery is to drop and recreate the `edu_cdc` slot and re-run a full
   `edu-cdc snapshot --force` (idempotent per-table replace) — this loses
   the ability to replay changes made only via the old slot, but bronze's
   append-only, source-fidelity design means a fresh snapshot is a safe,
   complete resync, not a partial one.
4. For a demo/dev host, the simplest preventive measure is not leaving
   the source database accepting writes (`just tick`) for long unattended
   periods without a corresponding `just ingest`.

### Failed dbt tests (triage)

1. Check severity first: `transform/dbt/target/run_results.json` (or the
   `dbt test`/`dbt build` console output) distinguishes `warn` from
   `error`. A `warn` on a test named for an injected defect class (invalid
   status, orphaned FK, duplicate, missing identifier, late-arriving,
   district mismatch) is expected — that is the DQ-surfacing behavior
   working as designed (ADR-0010), not a bug.
2. For an `error`-severity failure: run the failing test in isolation
   (`dbt test --select <test_name>`) and inspect its compiled SQL under
   `target/compiled/` to see exactly which rows fail.
3. Compare against `gold.dq_source_defect_summary` (or query
   `stg_sis__dq_injected_defects` directly) to check whether a failure
   count matches the datagen ground truth — a mismatch there points at a
   transformation bug (dedup/typing logic), not a source data issue.
4. Re-run `just quality` after fixing anything, so the persisted
   `dq.check_results` state reflects the corrected run — a fix in dbt
   models does not retroactively update previously persisted quality
   results.

### Superset import conflicts

Symptom: re-running `just superset-init` reports conflicts on dataset/
dashboard/database connection creation instead of updating in place.

Recovery:

1. Confirm the import script is targeting the same Superset instance/
   database backing store it was last run against — conflicts most often
   mean the metadata Postgres was reset (e.g. after a `local-down`/
   `local-up` cycle) while the import script's tracked identifiers assume
   prior state, or vice versa.
2. If assets were hand-edited in the Superset UI since the last import,
   decide whether the code-as-config import (dbt/YAML-driven) or the
   manual edit should win — the platform's stance is that dashboards are
   defined as code (`reporting/superset/`), so manual UI edits are
   expected to be overwritten by the next import, not preserved silently.
3. As a last resort, delete the conflicting dataset/dashboard/database
   entry via the Superset UI or API and re-run the import.

### kind cluster teardown / stuck deletion

```sh
just local-down
```

should complete cleanly. If `kind delete cluster --name edu-platform`
hangs (commonly due to a stuck finalizer on a PVC/LoadBalancer-type
Service), check `kubectl get pv,pvc -n data-platform` and
`kubectl get svc -n data-platform` for anything in a `Terminating` state
and, if genuinely stuck, remove finalizers manually
(`kubectl patch ... -p '{"metadata":{"finalizers":null}}' --type=merge`)
before retrying deletion. This is a local kind/Docker quirk, not an
application-level failure.

## 10. Azure equivalents

| Local action | Azure equivalent |
|---|---|
| `just local-up` | `just azure-plan` then `just azure-apply` (`cd infra/azure/envs/dev && tofu init && tofu plan` / `tofu apply`) |
| `just local-down` | `just azure-destroy` (`tofu destroy`) — irreversible; confirm the target environment and review the plan's destroy list first |
| `just endpoints` | `tofu output` in `infra/azure/envs/dev` (workspace URL, storage endpoints, Key Vault URI, etc.) |
| Local `.env` secrets | Azure Key Vault, referenced by managed identity — never place Azure secrets in `.env` |
| local replication-slot recovery | Databricks Lakeflow Connect / Airbyte's own connector-level recovery (implementation-specific; not the local wal2json procedure) |

**State recovery**: the dev environment defaults to local OpenTofu state
(no remote backend configured) so the module tree is usable before any
state-storage bootstrap; production use should configure the `azurerm`
backend via `infra/azure/envs/dev/backend.hcl` (copy from
`backend.hcl.example`, fill in the state storage account/container/key,
then `tofu init -backend-config=backend.hcl -migrate-state` to move
existing local state into the remote backend). If state is lost or
corrupted with real infrastructure already provisioned, recovery is
`tofu import` of each resource by its Azure resource ID back into a fresh
state file — tedious but bounded, since every resource address is known
from the module source; there is no undocumented manual configuration to
reconstruct (per `instructions.md`'s "no undocumented portal
configuration" rule), only the state file's record of what already
exists.

**Key rotation pointers**: secrets follow Key Vault + managed identity
wherever a module supports it (Postgres Flexible Server admin password,
Redis access key, Superset `SECRET_KEY`); rotation is a Key Vault secret
version update followed by a restart/re-pull of the consuming service
(Container Apps revision restart for Superset; Postgres Flexible
Server's own rotation flow for its admin credential). Exact
per-service rotation runbooks depend on infra module details not yet
finalized in `infra/azure/` — treat this section as a pointer to where
rotation must be wired (Key Vault as the single secret source per
module), not a verified step-by-step procedure.
