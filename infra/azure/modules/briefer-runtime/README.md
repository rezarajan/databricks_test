# briefer-runtime

Self-hosted [Briefer](https://github.com/briefercloud/briefer) (AGPLv3;
"Notion for data" -- notebooks, Notion-like reports, dashboards, multiplayer
data-apps) on Azure Container Apps. Stream D of `docs/plans/phase-next.md`.

Three resources in one dedicated Container Apps Environment:

| Resource | Containers | Purpose |
|---|---|---|
| `azurerm_container_app.app` | nginx, web, api, ai (same-revision sidecars) | User-facing tier. Public ingress lands on nginx (port 3000), which reverse-proxies `/api/*` to the api sidecar and everything else to web -- all over `127.0.0.1`, since sidecar containers in one Container App revision share a network namespace. |
| `azurerm_container_app.jupyter` | jupyter | The IPython kernel gateway. **This is where every Python block actually executes** -- it is the only place the Databricks connection needs to exist. Its own Container App (not a sidecar) because it has a different scaling/crash profile than the web tier, mirroring upstream's own Helm chart (a separate StatefulSet + Service, not a pod sidecar of `api`). |
| `azurerm_container_app_job.migrate` | migrate (briefer-api image, `npx prisma migrate deploy`) | One-shot Prisma migration, same pattern as `superset-runtime`'s `init` job -- trigger manually after first apply and after any image upgrade that ships a schema migration. |

## Why Briefer has no Databricks connector here

Briefer's built-in "Data sources" UI supports PostgreSQL, MySQL, BigQuery,
Redshift, Athena, and DuckDB-over-files (verified against the upstream
README, 2026-07-31) -- **no Databricks / Unity Catalog connector**. The
work-around used throughout this stream: every notebook/report/data-app talks
to `lakehouse.gold`/`lakehouse.dq` via a **Python block** using
`databricks-sql-connector`, wrapped in a one-liner helper
(`reporting/briefer/edu_lakehouse.py`: `gold()`, `dq()`, `sql()`) that is
baked into the jupyter image. See `reporting/briefer/README.md` for the full
compromise write-up (including the AGPLv3 implication) and
`docs/validation/briefer-databricks-connectivity.md` for the live
connectivity proof.

## api <-> jupyter: the one non-obvious wire

`api` needs to reach `jupyter`, but they are now two *separate* Container
Apps (crossing Azure's own ingress, not a shared docker/k8s network). This
was verified against Briefer's actual source rather than guessed:

- `apps/api/src/config/simple.ts`: `JUPYTER_PROTOCOL` env var, defaults to
  `"http"`, explicitly allows `"https"`; `JUPYTER_PORT` is optional (unset →
  `null` → the client uses the protocol's standard port).
- The official Helm chart (`chart/templates/jupyter-service.yaml` /
  `api-deployment.yaml`) sets `JUPYTER_HOST=briefer-jupyter-service`,
  `JUPYTER_PORT=8888`, no protocol override (plain HTTP, since a k8s
  `ClusterIP` Service is a raw TCP proxy with no TLS termination).

Azure Container Apps' internal ingress, unlike a k8s `ClusterIP` Service,
**always** terminates TLS -- there is no way to reach another app in the same
environment over plain HTTP through its built-in ingress. So this module
does the equivalent of the Helm chart's wiring, translated for that
constraint: `JUPYTER_PROTOCOL=https`, `JUPYTER_HOST=<jupyter app's internal
FQDN>`, `JUPYTER_PORT` omitted (defaults to 443). This is a config-only
translation of a switch Briefer's own code already exposes, not a fork or a
guess -- but it has **not** been exercised against a live deployment (no
`tofu apply` in this environment). If it turns out api's HTTP client to
Jupyter needs something this doesn't cover, the documented fallback is to
fold `jupyter` into `azurerm_container_app.app` as a fifth same-revision
sidecar (`JUPYTER_HOST=127.0.0.1`, `JUPYTER_PORT=8888`, `JUPYTER_PROTOCOL`
unset) -- a small, mechanical change, at the cost of losing jupyter's
independent scaling/restart boundary.

## Images

Pinned to `v0.0.111` across `briefer-web`/`briefer-api`/`briefer-jupyter`
(the newest tag published for those three as of 2026-07-31; `briefer-ai` also
has a `v0.0.112` but `v0.0.111` was used for version-parity across the set).
**Observation worth flagging to the operator**: Docker Hub shows no image
pushes for any of the four `briefercloud/*` repositories since March 2025,
consistent with the project's 2025 acquisition by Resend -- treat this as a
frozen/possibly-unmaintained upstream for anything beyond a demo (see
`reporting/briefer/README.md` "Maintenance risk").

- `briefer-web`, `briefer-api`, `briefer-jupyter`, `briefer-ai`: mirror into
  ACR before first deploy (this repo's convention -- see `superset-runtime`'s
  own `superset_image_repository`/`_tag` vars) with `az acr import`, e.g.:

  ```bash
  for repo in briefer-web briefer-api briefer-ai; do
    az acr import --name <acr_login_server_short_name> \
      --source docker.io/briefercloud/$repo:v0.0.111 --image $repo:v0.0.111
  done
  ```

  `briefer-jupyter` should NOT be mirrored verbatim -- build the derived
  image instead (bakes in `edu_lakehouse.py` + `databricks-sql-connector` so
  every notebook gets one-liner Databricks access for free):

  ```bash
  cd reporting/briefer
  az acr build --registry <acr_login_server_short_name> \
    --image briefer-jupyter:v0.0.111-edu -f jupyter-image/Dockerfile .
  ```

- `nginx:1.27.5-alpine`: pulled directly from Docker Hub (public, unmodified
  base image -- its routing config is supplied at container start via
  `command`/`args`, not baked into a custom image), no ACR mirror needed.

## Secrets

Generated by this module (hex, matching upstream's own `openssl rand -hex N`
convention in `start.sh` -- `random_id`'s hex output is byte-for-byte the
same encoding) and stored in Key Vault: `LOGIN_JWT_SECRET`, `AUTH_JWT_SECRET`
(24 bytes each), `ENVIRONMENT_VARIABLES_ENCRYPTION_KEY`,
`WORKSPACE_SECRETS_ENCRYPTION_KEY`, `DATASOURCES_ENCRYPTION_KEY` (32 bytes
each -- AES-256 key material), `JUPYTER_TOKEN` (24 bytes),
`AI_BASIC_AUTH_USERNAME`/`AI_BASIC_AUTH_PASSWORD` (12 bytes each). Postgres
password and Databricks PAT are supplied by reference (Key Vault secret IDs
from `postgres-flexible` / out-of-band, mirroring `superset-runtime`).

`OPENAI_API_KEY` is **not** a Key Vault secret -- it is set to the literal
string `sk-placeholder`, which is upstream's own default value in
`start.sh`. The `ai` sidecar is deployed for topology fidelity (api's own
healthcheck chain in upstream's compose depends on it being reachable) but
is **non-functional** without a real key. Wire one via the same KV-secret
pattern used everywhere else in this module to enable AI features.

**DEMO note (Databricks PAT)**: this module accepts a Key Vault secret ID for
a Databricks personal access token, same pattern as `superset-runtime`.
**PRODUCTION**: swap for OAuth M2M (client-credentials grant) against the
runner service principal (appId `333ec9ea-6c95-49e0-ad0e-336ba0f89819`) --
`edu_lakehouse.py` already branches on `DATABRICKS_CLIENT_ID`/
`DATABRICKS_CLIENT_SECRET` being set instead of `DATABRICKS_TOKEN`; only the
Container App env/secret wiring in this module would need the equivalent two
new variables (not yet added -- this module currently only wires the PAT
path), no notebook code changes needed either way.

## Postgres

Reuses the shared `postgres-flexible` server as an additional database
(`extra_databases += ["briefer"]` in `envs/dev/main.tf`) instead of standing
up a second Flexible Server -- the same option the plan explicitly offers
Stream C (Lightdash). Cheaper (one B1ms burstable server instead of two),
consistent with how `sis` is already an extra database on this same server.
Trade-off: shared blast radius (a maintenance restart on the server affects
Superset, Briefer, and the CDC source together) -- fine for dev/demo, split
out for production multi-tenancy isolation.

Briefer's `20250105002014_add_embedding_to_datasource_schema_table` Prisma
migration runs `CREATE EXTENSION IF NOT EXISTS vector;` (confirmed by reading
the migration SQL directly from the briefercloud/briefer repo) -- Azure
Postgres Flexible Server requires the `azure.extensions` server parameter to
allow-list `VECTOR` before that succeeds. `envs/dev/main.tf` sets
`module.postgres.azure_extensions = ["VECTOR"]` (a new, additive,
backward-compatible variable on the shared `postgres-flexible` module).

## Inputs / Outputs

See `variables.tf` / `outputs.tf`. Key inputs: `image_web`/`image_api`/
`image_ai`/`image_jupyter` (fully qualified ACR image refs),
`postgres_*` (from the shared `postgres-flexible` module),
`databricks_token_secret_id`/`databricks_host`/`databricks_http_path`
(wired onto the **jupyter** app, not the app tier -- Python blocks are where
Databricks queries run). Outputs: `app_fqdn` (what users open),
`jupyter_fqdn`, `migrate_job_id` (to trigger post-apply).

## Untested / known gaps

1. **api <-> jupyter over Container Apps internal ingress** (see above) --
   translated from Briefer's own documented config switch, not guessed, but
   not exercised live.
2. **`PYTHON_ALLOWED_LIBRARIES`** -- unclear from upstream docs whether this
   is an enforced sandbox allow-list or a UI display hint; included
   `databricks-sql-connector` in the list either way so it doesn't silently
   omit the one package the whole Databricks work-around depends on.
3. **No `tofu apply`** against this module in this environment (shared
   state, per the global rule) -- `tofu fmt` + `tofu validate` only.
4. **Custom jupyter image build** (`reporting/briefer/jupyter-image/`) is
   authored but not built/pushed here (no Azure creds / no guarantee of a
   local Docker daemon in this environment) -- the `az acr build` command
   above is the exact operator step.
