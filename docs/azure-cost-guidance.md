# Azure cost guidance

**All figures below are rough, non-contractual, order-of-magnitude
monthly USD estimates as of ~2026-07, based on public Azure list pricing
patterns for the relevant SKUs at typical low/dev volumes.** They are not
a substitute for the Azure Pricing Calculator, a real quote, or an actual
billed invoice — actual cost depends on region, committed-use discounts,
negotiated pricing, egress, and real usage volume. Treat every number here
as "the right order of magnitude to budget against," not a guarantee.
Re-verify before any real spend decision.

## 1. Cost-sensitive SKU choices (dev environment defaults)

| Component | Dev-sized SKU | Rough $/month (estimate) | Notes |
|---|---|---|---|
| Azure Databricks workspace | Premium tier, no all-purpose cluster running by default | ~$0 idle (control plane) + per-DBU compute cost when jobs run | Workspace itself has no fixed monthly fee; cost is driven almost entirely by compute usage (DBU-hours), see below |
| Databricks SQL warehouse | Serverless, 2X-Small (or smallest available), `auto_stop_mins` short (5–10 min) | ~$50–150/month at light, intermittent dev/demo usage | Dominated by DBU-hours actually consumed; auto-stop is the single biggest lever here (see §2) |
| ADLS Gen2 (Standard, LRS, Hot tier) | A few GB–low tens of GB of seeded/demo data | ~$1–5/month storage + negligible transaction cost at this scale | Storage cost is trivial at PoC data volumes; grows with real production ingestion volume and retention |
| VNet + private endpoints | 1 VNet, ~5–6 private endpoints (storage×2, Key Vault, Postgres, Redis, ACR) | ~$35–50/month (private endpoints billed per endpoint-hour + processed data) | Private endpoint count is a direct, linear cost lever |
| Private DNS zones | ~5 zones + VNet links | ~$2–3/month | Negligible |
| Log Analytics workspace | Pay-as-you-go, Databricks/Container Apps/Postgres/Redis diagnostics | ~$10–100+/month depending on ingestion volume | Highly variable — the biggest "surprise cost" lever in the whole stack if diagnostic settings are verbose (see §2) |
| Key Vault | Standard tier, RBAC mode | ~$1–3/month at low operation volume | Negligible at this scale |
| Azure Container Registry | Basic tier | ~$5/month | Sufficient for a small number of images (Superset custom image) |
| PostgreSQL Flexible Server (Superset metadata) | Burstable `B1ms` (1 vCore, 2 GiB), 32 GiB storage | ~$25–40/month | Right-sized for Superset's metadata DB at low concurrency; not sized for production BI load |
| Azure Cache for Redis (Superset cache) | Basic C0 (250 MB) | ~$15–20/month | Sufficient for Superset result-cache at dev scale; Basic tier has no SLA — acceptable for dev/PoC only |
| Azure Container Apps (Superset) | Consumption plan, 0.5–1 vCPU / 1–2 GiB, scale-to-zero enabled | ~$0–30/month depending on actual traffic (scale-to-zero when idle) | Consumption billing means near-zero cost when nobody is viewing dashboards; cold-start latency is the trade-off |
| **Rough dev-environment total** | | **~$150–400/month** | Dominated by SQL warehouse usage pattern + Log Analytics ingestion; both are directly tunable (§2) |

Production sizing (larger SQL warehouse cluster sizes, General Purpose/
Memory Optimized Postgres tier, Standard/Premium Redis, higher Container
Apps replica minimums, longer Log Analytics retention, zone-redundant
storage) will be a materially larger multiple of the dev estimate above —
budget a fresh estimate against real expected query concurrency and data
volume before committing to a production tier; do not extrapolate linearly
from the dev numbers.

## 2. Biggest cost levers, in priority order

1. **SQL warehouse auto-stop.** The single largest controllable Databricks
   cost is compute left running idle. `auto_stop_mins` should be short
   (5–10 minutes) for dev/demo warehouses; every extra idle minute is
   billed DBU-hours for zero query value. Serverless warehouses bill only
   for actual query execution time once stopped, making auto-stop the
   highest-leverage single setting in the whole stack.
2. **Databricks workspace tier and cluster policy.** Premium tier
   (required for Unity Catalog / RBAC / audit logging) costs more per DBU
   than Standard, but is mandatory here per `instructions.md`'s governance
   requirement — this is a non-negotiable baseline cost, not a lever to
   cut. The actual lever is *cluster/warehouse size and count*: keep dev
   environments to the smallest warehouse size that meets the workload,
   and avoid provisioning always-on all-purpose clusters for workloads
   that only need job/SQL-warehouse compute.
3. **Private endpoint count.** Each private endpoint is billed per hour
   plus processed data — six or more endpoints (ADLS ×2, Key Vault,
   Postgres, Redis, ACR) accumulate a real fixed monthly cost regardless
   of usage. Consolidate where architecturally acceptable (e.g., a single
   endpoint per service rather than per-container where the service
   supports it) and avoid adding endpoints for services that do not
   strictly require private connectivity in a given environment tier.
4. **Log Analytics ingestion volume.** Diagnostic settings that ship
   verbose logs (all Databricks audit categories, all Container Apps
   console logs, Postgres query logs at high verbosity) from every module
   can dominate the bill in a way that is easy to miss until the invoice
   arrives. Levers: scope diagnostic categories to what is actually needed
   per environment (e.g., audit logs everywhere, but verbose query/console
   logs only in environments actively being debugged), set workspace daily
   ingestion caps for non-production environments, and choose a shorter
   retention period for dev/demo data.
5. **Azure Container Apps consumption vs. minimum replicas.** Scale-to-zero
   keeps idle Superset cost near zero but introduces cold-start latency on
   the first request after idle; setting a minimum replica count above
   zero trades a small fixed monthly cost for responsiveness — a
   reasonable production choice, an unnecessary dev/demo cost.
6. **Storage lifecycle management.** Bronze's append-only design means
   storage grows monotonically with ingestion volume and never
   self-prunes; without a lifecycle policy (tiering old, rarely-queried
   partitions to Cool/Archive, or defining a retention/expiration policy
   for genuinely disposable historical CDC data), storage cost creeps
   upward indefinitely. For this reference dataset's volume, this is not
   yet material, but any production deployment ingesting real operational
   volume over months/years should have an explicit ADLS lifecycle policy
   from day one rather than retrofitting one after storage cost becomes
   visible.

## 3. Dev vs. production sizing guidance

| Dimension | Dev / PoC | Production |
|---|---|---|
| SQL warehouse | Smallest serverless size, short auto-stop, single warehouse | Sized to actual concurrent query load; consider a separate warehouse per workload class (ETL vs. BI) so one does not starve the other |
| Databricks compute for dbt jobs | Job clusters sized minimally, terminate on completion | Job clusters or a dedicated warehouse sized for the actual dbt build's data volume/parallelism; consider cluster pools to cut cold-start time if jobs run frequently |
| PostgreSQL Flexible Server (Superset) | Burstable B-series | General Purpose tier once concurrent dashboard users are non-trivial; enable zone redundancy/HA if Superset uptime is a real SLA, not just a demo |
| Redis (Superset cache) | Basic (no SLA) | Standard or Premium (SLA-backed, persistence/clustering options) once Superset caching correctness/availability matters operationally |
| Container Apps (Superset) | Scale-to-zero, low resource requests | Minimum replica ≥1 (avoid cold starts for real users), higher CPU/memory per revision, consider a dedicated workload profile for predictable-latency workloads |
| Storage redundancy | LRS (locally redundant) | ZRS or GRS depending on the organization's actual RPO/RTO requirement — this is a real trade-off decision, not a default upgrade |
| Log Analytics retention | Short (30 days or less), capped daily ingestion | Retention aligned to actual compliance/audit requirements; ingestion caps set deliberately, not left unbounded |
| Private endpoints | Same set as production (this is a security/architecture requirement, not a cost-tunable dev/prod difference) | Same |
| Networking | Single region, minimal subnet set | Consider multi-region/DR posture only if the organization's actual availability requirements demand it — do not add this cost speculatively |

## 4. Caveat

This document intentionally avoids fabricating precise invoice-level
numbers. Before committing budget, regenerate estimates using the current
Azure Pricing Calculator for the target region and actual expected volume
(query concurrency, data volume, log ingestion rate, dashboard traffic) —
the ranges above are a starting planning anchor, dated 2026-07, and will
drift as Azure pricing changes.
