# Viz layer — live Azure deployment evidence (2026-08-05/06)

All four bake-off frontends are deployed to Azure Container Apps (shared
Consumption environment `agreeabletree-50d4e1c4`, RG `Databricks`, eastus),
externally reachable over HTTPS, and verified usable against the live
Databricks SQL warehouse `dbsql-edu-dev-eus-01` (e62e2fe023b9a49b).

## Final reachability sweep (curl -L, public FQDNs)

| App       | URL                                                                                | Result |
|-----------|------------------------------------------------------------------------------------|--------|
| Superset  | https://ca-edu-dev-eus-01-superset.agreeabletree-50d4e1c4.eastus.azurecontainerapps.io  | 200 (0.38s) |
| Lightdash | https://ca-edu-dev-eus-01-lightdash.agreeabletree-50d4e1c4.eastus.azurecontainerapps.io | 200 (0.30s) |
| Briefer   | https://ca-edu-dev-eus-01-briefer.agreeabletree-50d4e1c4.eastus.azurecontainerapps.io   | 200 (0.29s) |
| dashapp   | https://ca-edu-dev-eus-01-dashapp.agreeabletree-50d4e1c4.eastus.azurecontainerapps.io   | 200 (1.09s) |

All five Container Apps (incl. the internal `briefer-jup` runtime) report
`Running` / `Succeeded`.

## Usability verification (live API calls)

* **Superset** — `POST /api/v1/security/login` (admin + Key Vault
  `ca-edu-dev-eus-01-superset-admin-password`) returns a JWT; 3 dashboards
  present (Executive Overview, Attendance Operations, Data Quality);
  `GET /api/v1/chart/16/data/` → `status: success, rows: 250`.
* **Lightdash** — org "Education Data Platform" registered; project
  `Education` (uuid 981ae021-44c6-44dc-a754-c37bba118fbc) deployed from
  `transform/dbt` (`--target databricks`, 29 explores) with warehouse
  credentials; 17 charts + 4 dashboards uploaded from
  `reporting/lightdash/lightdash/`; live `runQuery` on
  `mart_metrics_overall` returned real rows (attendance 94.9% AY2026 /
  90.9% AY2025, enrolled 989 / 1,200).
* **Briefer** — Prisma migration job `caj-edu-dev-eus-01-briefer-mig`
  Succeeded (first successful run); workspace "Education Data Platform"
  created via `POST /api/auth/sign-up/password` (201); sign-in returns 200;
  `GET /api/readyz` 200 through the external ingress. Dashboard content is
  a documented manual click-path (`reporting/briefer/CLICKPATH.md`) since
  Briefer has no content import API.
* **dashapp** — all four routes (`/executive`, `/attendance`,
  `/intervention`, `/quality`) return 200 in 1.3–3.0s with SSR data from
  the Statement Execution API.

## Defects found and fixed (in order)

1. **Lightdash: mandatory S3 results storage** (startup abort, `parseConfig`).
   Lightdash ≥1.x hard-requires S3-compatible storage; Azure has no native
   S3 API. Fixed in `modules/lightdash-runtime`: MinIO server + `mc`
   bucket-init sidecars (localhost-only, ephemeral by design), images
   mirrored into ACR via the ARM `importImage` action
   (`minio:RELEASE.2025-04-22T22-12-26Z`, `mc:RELEASE.2025-04-16T18-13-26Z`
   — same pins as `infra/local/k8s/base/minio/`).
2. **Lightdash: Azure PG extension allow-list.** knex migrations CREATE
   EXTENSION `uuid-ossp`, `citext`, `ltree` (surfaced one at a time).
   `azure_extensions` now `["VECTOR","UUID-OSSP","CITEXT","LTREE","PGCRYPTO","PG_TRGM"]`.
3. **Briefer: TLS fix was committed but never applied** (commit 8e4bf21).
   Applied; new revision healthy; migration job then succeeded.
4. **Ingress regression risk: `*_ingress_external` defaults are false.**
   The first converging apply flipped lightdash/briefer to VNet-internal
   (Azure's "Unavailable" 404 page). `dev.tfvars` now pins
   `lightdash/briefer/dashapp_ingress_external = true` (user-approved,
   same TEMPORARY dev posture as Superset).
5. **dashapp scale-to-zero cold starts >60s** read as an outage.
   `dashapp_min_replicas = 1` in dev.tfvars.
6. **Superset admin login 401.** The state rebuild regenerated
   `random_password.admin_password` (KV rotated, DB hash not — `create-admin
   || true` no-ops on an existing user). Fixed with a user-approved one-off
   execution of `caj-edu-dev-eus-01-superset-init` overriding the command to
   `superset fab reset-password` (ARM `jobs/.../start` with a template
   override; the CLI's `--command` flag can't pass `-c`).
7. **Lightdash semantic layer missing from the integration branch.** The
   fd4b146 integration deliberately dropped the UI branches' dbt copies —
   including `feat/ui-lightdash`'s `meta.dimension/metrics/joins` blocks in
   `_marts.yml`, so every explore compiled with **zero metrics** and all
   chart field IDs dangled. Restored via a three-way merge
   (base `3a3bad3`) keeping main's Stream-B contracts/tests verbatim and
   layering the meta blocks on; `mart_intervention_impact`'s join drops the
   branch's `CAST AS VARCHAR` (school_id is BIGINT end-to-end after the
   integrate/data-pipeline reconciliation). `dbt parse` passes on both
   `local` and `databricks` targets.

## Known gaps (documented, deferred)

* Lightdash **Data Quality** dashboard references `rpt_dq_*` models not on
  this branch (fd4b146's documented post-bakeoff deferral). Its charts
  uploaded but will error when opened; the other 3 dashboards are live.
* `mart_student_participation` metric keys clash with same-named dimension
  columns (Lightdash "dimensions take priority" compile warnings, present on
  the original branch too) — those 6 metrics are skipped.
* ACR data plane is network-Denied from outside (defaultAction=Deny drift vs
  `acr_bootstrap_open=true` intent); imports used the ARM `importImage`
  action instead, so nothing was loosened.
* Briefer/Lightdash reuse `databricks-superset-pat` (the
  `databricks-lightdash-pat` KV secret was never minted; dashapp already
  documents this same demo shortcut). `set_warehouse_connection.sh`'s PATCH
  payload 500s against Lightdash 1.58 — warehouse credentials were pushed
  via `lightdash deploy --create` (profile-derived) instead.

## Converged

Targeted `tofu plan` over `module.{superset,lightdash,briefer,dashapp,postgres}`:
no resource changes (only stale `*_fqdn` output values refresh).

## Credentials (dev)

* Superset: `admin` / KV `ca-edu-dev-eus-01-superset-admin-password`.
* Lightdash + Briefer: `rezarajan@gmail.com` (password shared out-of-band
  with the operator; set 2026-08-06).
