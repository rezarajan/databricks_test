# Post-mortem: provisioning an Azure + Databricks data platform, and whether it was worth it

**Audience:** engineering leadership, platform/architecture, and decision-makers
weighing a managed lakehouse (Databricks on Microsoft Azure) against a
self-managed open-source stack.
**Status:** the platform is provisioned and converged; the end-to-end data flow
is blocked on one outstanding permission grant (documented, one-line fix).
**Purpose:** evaluate the real effort, the organizational prerequisites, and —
critically — whether Databricks earned its place versus open-source alternatives
that carry no licensing cost.

---

## 1. Executive summary

We set out to deploy an education-reporting data platform on Microsoft Azure
using Databricks (Unity Catalog governance, serverless analytics, and — on paper
— Databricks' managed change-data-capture connector for ingestion), fully
described in infrastructure-as-code so the whole stack could be rebuilt on
demand.

We succeeded in provisioning the platform and proving the data logic (the
identical open-source stack passes 199 data tests locally). But the path was
dominated by **two recurring classes of friction**:

1. **Permission choreography.** The deploying operator held least-privilege
   access (Contributor on one resource group). Again and again, a step required a
   privilege the operator did not have — registering resource providers, creating
   role assignments, granting a storage delegation-key permission — each forcing a
   hand-off to a more-privileged administrator. None of these are code defects;
   all are organizational-access gaps.

2. **A managed feature that looked ideal but was locked behind a human gate.**
   The headline reason to use Databricks for ingestion was **Lakeflow Connect**,
   its managed PostgreSQL change-data-capture connector. It turned out to be a
   **Public Preview** that must be enabled by "reaching out to your Databricks
   account team" — not a self-service setting, and impossible to enable through
   code or an application-programming-interface. We had to **hand-roll change
   data capture anyway** — using the very open-source engine we had already built
   for the local stack.

The uncomfortable finding: **the single biggest reason to pay for Databricks in
this build evaporated behind a preview gate, and we delivered the capability with
free open-source software instead.** That does not mean Databricks is the wrong
choice in general — it means the choice must be made with clear eyes about
organizational readiness and where the managed value actually lands.

---

## 2. Objective and scope

- Deploy a medallion-architecture lakehouse (raw → cleansed → curated →
  data-quality layers) with governed metrics for an education-reporting domain.
- Cloud-native and serverless where possible; all workflows orchestrated in the
  cloud, developers working inside the workspace.
- Everything reproducible from `terraform apply` — no manual quests.
- Live streaming change data capture from a source PostgreSQL database into the
  raw layer.

---

## 3. What was delivered

- **Substrate (Microsoft Azure):** virtual network with private endpoints,
  Data Lake Storage, Key Vault, container registry, PostgreSQL (source and the
  reporting application's metadata store), Redis, a Databricks workspace, and the
  Superset reporting application on Container Apps.
- **Governance:** Unity Catalog metastore attached, a `lakehouse` catalog with
  raw/cleansed/curated/data-quality schemas, grants as code.
- **Analytics:** a serverless SQL warehouse; the transformation logic in dbt
  (identical models run locally on Trino and on Databricks).
- **Ingestion:** our own change-data-capture engine (PostgreSQL logical decoding
  via the `wal2json` output plugin → the raw layer), running as a **continuous
  Databricks job** on a virtual-network-attached cluster, after Databricks' own
  managed connector proved unavailable.
- **Reporting:** Superset dashboards and datasets as code.

Everything is in infrastructure-as-code; the only steps a human must perform are
the privileged access grants (Section 6) and the one vendor preview enrollment.

---

## 4. The journey: what actually happened

The obstacles cluster into a small number of themes. The pattern matters more
than any single item.

### 4.1 Access and privilege gaps (recurring)

| Obstacle | Consequence | Resolution |
|---|---|---|
| Operator had Contributor on one resource group only, no subscription rights | Could not create resource groups or register resource providers | Deployed into an existing resource group; assumed pre-registered providers |
| Resource-provider registration refused | Deploy aborted at provider startup | Set the code to skip auto-registration; an administrator registered the provider once |
| Could not write role assignments (Contributor excludes this) | The identity module's grants failed; later the Key Vault grant and the storage delegation-key grant failed | Each required a hand-off to an administrator with User Access Administrator |
| Storage delegation-key permission missing | First managed-table write failed; the whole data flow blocked | One-line grant requested from the platform administrator (outstanding) |

**Theme:** least-privilege is correct, but *nobody had assembled the full set of
privileges the pipeline needs into a single automation identity.* The result was
an operator repeatedly stuck waiting for a human.

### 4.2 Private networking versus managed/serverless compute

Storage, Key Vault, the registry, and PostgreSQL were private-endpoint-only.
Serverless Databricks compute runs in Databricks' own network and could not reach
them. We resolved ingestion by using a **classic virtual-network-attached
cluster** (which lands in our network and reaches the private resources) and kept
serverless for the bursty analytics side. Bootstrap "open" toggles were needed so
the operator, outside the virtual network, could write secrets and push images
during the initial build.

### 4.3 Databricks' two-level model and the metastore

Databricks separates the **account** (owns the metastore) from the **workspace**
(owns catalogs and jobs). Metastores are one-per-region and new workspaces
auto-attach. Account administration is bootstrapped from a top-level directory
administrator. This is a legitimate design, but it adds a second permission and
mental model that a newcomer must absorb before anything works.

### 4.4 The Lakeflow Connect preview gate (the pivotal obstacle)

- On paper: a **managed** PostgreSQL change-data-capture connector — no code to
  own, exactly the "use the platform" story.
- In practice: creating the *connection* worked (that is the query-only
  federation feature, generally available) — which **misled us into believing
  change data capture was enabled**.
- The actual change-data-capture pipeline is a **Public Preview** gated at the
  workspace level. There is **no self-service toggle** (we checked both the
  account and workspace preview pages), it **cannot** be enabled through the
  settings application-programming-interface, and the documentation says to
  "reach out to your Databricks account team to enroll."
- For an account without a standing vendor relationship, that means an open-ended
  wait on a human — the antithesis of "rebuild the stack on demand."

**We pivoted** to running our own change-data-capture engine — the same one built
for the local open-source stack — as a continuous Databricks job, changing only
its write target to Databricks' table format. It works, is fully in our control,
and required no vendor enrollment.

### 4.5 Smaller but instructive traps

- The Databricks jobs clone the code repository at run time, so **code must be
  pushed, not merely committed**, before a run — a stale-code failure cost a
  cycle.
- A Key-Vault-backed secret scope needs a role assignment the operator could not
  make; we used a Databricks-managed secret scope sourced from Key Vault instead —
  still no plaintext password in any job.
- Creating a directory application without an owner blocked service-principal
  creation until an owner was set.

---

## 5. Effort and requirements: provisioning versus maintenance

### 5.1 Provisioning (one-time, but heavy)

- **Multi-phase deployment is inherent**, not incidental: the substrate must
  exist before the Databricks providers can be configured, so the apply runs in
  ordered phases (substrate → workspace → governance → jobs).
- **Permission choreography** dominated calendar time — not compute, not code.
- **Image build and preview enablement** are out-of-band steps.
- **Skill breadth required is wide:** Azure networking and Role-Based Access
  Control, Terraform, Databricks' two-level model, Unity Catalog storage
  credentials, identity/directory administration, and data engineering — rarely
  all present in one person.

### 5.2 Maintenance (ongoing)

- Databricks runtime version upgrades and preview-to-general-availability
  migrations.
- Cluster and warehouse right-sizing and cost monitoring (Databricks is billed in
  consumption units **on top of** Azure infrastructure cost).
- Change-data-capture operational care: a logical replication slot that is not
  consumed will accumulate write-ahead-log data and can fill the source database —
  it must be monitored.
- Secret rotation, periodic Role-Based Access Control review, re-locking the
  bootstrap "open" toggles, and keeping the private-networking posture intact.
- Vendor relationship management for previews and support.

---

## 6. How an organization must be structured to run this

The recurring failure mode was **a capable builder blocked by missing
privileges held by no clearly-accountable function.** Success requires the
following profiles to exist and to be reachable quickly.

### 6.1 Required profiles / functions

| Function | Owns | Why it is essential here |
|---|---|---|
| **Cloud platform / landing-zone team** | Subscription, resource-provider registration, networking, and — crucially — the **automation identity that can create role assignments** | Every hand-off in Section 4.1 belonged here. Without it, deploys stall on favors. |
| **Data platform engineering** | Terraform, Databricks build, ingestion, transformation | The actual builders. |
| **Databricks account governance** | Metastore, account-level service principals, **and the vendor relationship for preview enrollment** | The Lakeflow gate (Section 4.4) is unowned without this function. |
| **Identity / Microsoft Entra ID administration** | Application registrations and service-principal lifecycle | Automation identities cannot be created or governed otherwise. |
| **Security / governance** | Least-privilege review, secret management, blast-radius analysis, network posture | Ensures the "open" bootstrap toggles are re-locked and grants stay minimal. |
| **Financial operations (cost management)** | Consumption-unit and licensing cost oversight | Databricks adds a licensing meter most open-source stacks do not have. |

### 6.2 New functions that likely must be created

1. **A continuous-integration/continuous-delivery platform identity with User
   Access Administrator** on the target scope. This is the single highest-leverage
   change: it removes *every* manual role-assignment hand-off and makes the
   "rebuild from code" promise real. Its absence is the root cause of most delay
   in this project.
2. **A vendor-preview / feature-enablement liaison** inside Databricks account
   governance — a named owner of the account-team relationship who can get preview
   features (like Lakeflow Connect change data capture) enabled on a predictable
   timeline.

### 6.3 Consequences of not creating them

- **Chronic blocking and key-person dependency.** Deploys wait on ad-hoc admin
  favors; the "rebuild on demand" guarantee is false in practice.
- **Unadoptable managed features.** Preview-gated capabilities cannot be taken up
  in time, so teams re-implement them (as we did with change data capture),
  erasing the reason to pay for the managed platform.
- **Security drift.** Temporary "open" network toggles stay open because no one
  owns re-locking them.
- **Unmanaged cost.** Consumption and licensing meters run without oversight.

---

## 7. Critical evaluation: Databricks versus pure open-source

This is the decision the effort was really testing. We have a rare, direct
comparison: **the same medallion pipeline exists twice** — once on Databricks,
once on a free open-source stack (kind/Kubernetes, MinIO object storage,
Lakekeeper Iceberg catalog, Trino query engine, PostgreSQL, Redis, Superset, our
`wal2json`-based change-data-capture engine, and dbt on Trino). The open-source
version passes 199 data tests and required no licensing and no vendor enrollment.

### 7.1 Where Databricks genuinely adds value

- **Unified governance** (Unity Catalog): one place for catalogs, permissions,
  lineage, and audit across all data and compute. Re-creating this on open-source
  is real, ongoing work.
- **Serverless elasticity**: fast-starting, scale-to-zero analytics compute with
  no cluster to operate.
- **Reduced operations burden at scale**: managed Spark runtime, upgrades,
  autoscaling, and vendor support — fewer specialists needed to keep it running.
- **Collaboration and enterprise features**: notebooks, jobs, access controls, and
  compliance certifications that large or regulated organizations require.

### 7.2 Where Databricks cost us, in this build

- **Preview gates behind a human.** The one feature we most wanted (managed change
  data capture) could not be enabled by code or self-service; it needed an
  account-team request with no committed timeline. This directly violated the
  automatability requirement.
- **We hand-rolled the capability anyway** — so for this workload the managed
  promise did not pay off, while the licensing meter still runs.
- **Coupling to Azure Role-Based Access Control subtleties.** The storage
  delegation-key failure is invisible until the first managed-table write and
  requires niche knowledge to diagnose.
- **Two-level account/workspace model** adds permission and cognitive overhead.
- **Vendor lock-in** to the catalog, table format, and orchestration.
- **Licensing cost** on top of Azure infrastructure.

### 7.3 Where pure open-source cost us

- **You operate everything.** We hit query-engine memory tuning, catalog service
  setup, and storage wiring ourselves. At scale this is a standing platform team.
- **No managed governance surface, no vendor support line, no built-in
  compliance attestations** — these must be assembled and maintained.
- **High availability, scaling, and upgrades are your problem.**

### 7.4 The honest weighing

| Dimension | Databricks | Pure open-source |
|---|---|---|
| Time to a *governed* platform | Faster **if** account team + privileges are ready | Slower; you build governance |
| Automatability actually achieved here | Broken by the preview gate | Full — no gates, no licensing |
| Ingestion (our core need) | Managed option was unavailable; we built our own | We built our own (same engine) |
| Ongoing operations burden | Lower at scale | Higher; needs a platform team |
| Cost | Azure infrastructure **plus** consumption/licensing | Azure/compute infrastructure only |
| Vendor dependency | High (features, previews, support) | Low |
| Best fit | Large/regulated org with a platform team **and** an active Databricks account relationship | Resource-constrained org with strong engineering that values control and predictability |

**Conclusion.** For **this** effort — a resource-constrained setting, no standing
Databricks account-team relationship, and ingestion as the core need — the
managed platform's decisive advantage did not materialize: the flagship
ingestion feature was gated behind a human, and we delivered it with free
software we already owned. In that situation a well-run open-source stack is
**more predictable and fully automatable**, at the cost of carrying the
operations yourself.

Databricks becomes the better economic choice when the organization (a) has a
platform team that makes its operations burden a non-issue, (b) has an active
vendor relationship so preview features arrive on a known timeline, and (c)
values unified governance and serverless elasticity enough to justify the
licensing meter. **The deciding factor is organizational readiness, not the
technology's raw capability.** Absent that readiness, paying for a managed
platform buys obstacles (preview gates, permission subtleties, vendor
round-trips) without the payoff.

---

## 8. Recommendations

1. **Create the continuous-integration platform identity with User Access
   Administrator** before any further work. It removes the dominant source of
   delay and makes "rebuild from code" true.
2. **Assign a named owner of the Databricks account-team relationship** and start
   the Lakeflow Connect preview enrollment now, so the managed path exists as a
   future option even though we shipped our own engine.
3. **Decide Databricks-versus-open-source on organizational readiness, not
   features.** If the two functions above cannot be staffed, the open-source stack
   is the more honest fit and is already proven.
4. **Keep the ingestion engine portable** (as built) so the platform is not held
   hostage to any single managed feature's availability.
5. **Institutionalize the security posture**: re-lock bootstrap toggles, schedule
   Role-Based Access Control reviews, and monitor the replication slot.

---

## 9. Appendix: obstacle log (chronological themes)

1. Least-privilege operator: no subscription rights, no resource-group creation.
2. Resource-provider registration refused → skip in code; administrator
   registered once.
3. Private endpoints unreachable from outside the virtual network → bootstrap
   "open" toggles for the initial build.
4. Storage container name too short; blob versioning incompatible with hierarchical
   namespace → code fixes.
5. Databricks account did not exist / two-level model / metastore-per-region →
   attach existing metastore.
6. Directory application created without an owner blocked service-principal
   creation → set owner.
7. Azure DevOps federated repository access needed an org-membership privilege the
   operator lacked → pivoted to a public repository for the demonstration.
8. Lakeflow Connect PostgreSQL change data capture gated behind Public Preview
   enrollment (no self-service, no application-programming-interface) → built our
   own change-data-capture engine.
9. Managed secret scope: Key-Vault-backed scope needed a role assignment the
   operator lacked → Databricks-managed scope sourced from Key Vault.
10. Job runs use cloned repository code → must push before running.
11. Managed-table write failed for lack of the account-scope storage
    delegation-key permission → one-line administrator grant (outstanding).
