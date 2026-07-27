# ADR-0008: Superset on Azure Container Apps (not AKS/App Service), with PostgreSQL Flexible + Azure Cache for Redis

Status: Accepted (2026-07-27)

## Context

`instructions.md` mandates Apache Superset as the reporting layer and
requires the platform's infrastructure list to include "runtime
infrastructure for Apache Superset," "PostgreSQL backing store for
Superset," and "Redis or equivalent where required by Superset production
operation." Superset in production topology needs: a web/app container, a
metadata database (Postgres), a cache/results backend (Redis), and
optionally Celery workers for async queries/alerts/reports. This is one
long-running web service plus supporting managed data stores — not a
multi-service, custom-scheduling workload, and the platform otherwise
keeps the "external orchestrator" surface intentionally minimal (ADR-0009).

Three plausible Azure runtimes: AKS (a second Kubernetes cluster, alongside
the Databricks-managed compute), App Service (PaaS web apps), and Azure
Container Apps (serverless containers on managed Kubernetes/KEDA,
consumption-billed).

## Decision

Run Superset on **Azure Container Apps** (Consumption workload profile),
with:

* **PostgreSQL Flexible Server** (private access) as the metadata database
  (db `superset`), matching the local stack's `postgres-platform` service.
* **Azure Cache for Redis** (Basic/Standard by variable) as the Superset
  cache/results backend, matching the local `redis` service.
* A custom container image (Superset base image + pinned
  `trino[sqlalchemy]`/`databricks-sql` driver + `psycopg2-binary`) pushed to
  ACR, deployed as the Container Apps app plus an init job (`superset db
  upgrade`, `superset init`, admin bootstrap) — mirroring the local k8s
  init Job pattern in `infra/local/k8s/base/superset/`.
* Scale rules appropriate to a low/bursty-traffic BI tool (scale-to-zero
  or a small minimum replica count, by environment).

Rejected alternatives:

* **AKS** — the most capable and most Kubernetes-portable option (would
  let the same kustomize manifests used locally run nearly unchanged on
  Azure), but stands up an entire second Kubernetes control plane and
  node pool purely to run one web app plus supporting stores, which is
  disproportionate operational and cost overhead against
  `instructions.md`'s cost-sensitivity expectations, and duplicates
  cluster-lifecycle concerns the platform does not otherwise need since
  Databricks (not a customer-managed k8s cluster) is the compute platform.
  Reconsider if Superset's scale/availability requirements grow beyond
  what Container Apps comfortably provides, or if co-locating Superset
  with other containerized services on one cluster becomes valuable.
* **App Service (Web App for Containers)** — simpler mental model than
  Container Apps for a single web app, but weaker native support for
  event-driven/KEDA-style scaling and background job patterns Superset's
  async query/report features benefit from, and less natural
  multi-container composition (init job + web app) than Container Apps'
  jobs feature. Container Apps' consumption pricing and scale-to-zero also
  suit a demo/PoC-weighted cost profile better.
* **Self-managed VM(s)** — rejected outright; violates the "no manually
  provisioned infrastructure" and "declarative and reproducible" rules.

## Consequences

* Superset's Azure runtime is serverless-billed (pay for actual
  consumption), which is favorable for a PoC/reference deployment with
  intermittent traffic, at the cost of cold-start latency after
  scale-to-zero — acceptable for this workload, called out explicitly in
  `docs/azure-cost-guidance.md`.
* The Superset container image, database schema, and init sequence are
  intentionally the same shape locally (k8s Job) and on Azure (Container
  Apps job) — this is the one component where the *deployment mechanism*
  differs (k8s manifests vs. Container Apps resources) while the
  *container image and bootstrap steps* stay identical, minimizing
  drift risk.
* No Celery workers are deployed in either environment initially (async
  query/report features are off); if alerting/reports-by-email or heavy
  async queries become a requirement, that reintroduces a worker
  component and is a scope decision for a future ADR, not an implicit
  addition.
