# Briefer content (Stream D) [RETIRED]

> **RETIRED 2026-08-06 (user decision).** Briefer cannot be configured
> entirely through IaC: its notebook/report/dashboard content has no
> export/import or API surface (upstream briefercloud/briefer#55), leaving a
> manual click-path as the only content-deployment mechanism — which fails
> the platform's everything-as-code bar. The Container Apps
> (`ca-…-briefer`, `ca-…-briefer-jup`), migrate job, generated Key Vault
> secrets, unused identity, and the `briefer` app database were destroyed
> via tofu (23 resources). Code kept for reference only.

Self-hosted [Briefer](https://github.com/briefercloud/briefer) ("Notion for
data": notebooks, Notion-like reports, dashboards, multiplayer editing),
deployed on Azure Container Apps by
`infra/azure/modules/briefer-runtime/` (see that module's README for the
IaC/topology side). This directory holds everything on the *content* side:
the Databricks work-around helper, the block source for the deliverables,
and the click-path to reproduce them.

## The Databricks-via-Python compromise (read this first)

Briefer's built-in "Data sources" panel supports PostgreSQL, MySQL, BigQuery,
Redshift, Athena, and DuckDB-over-files -- **no Databricks or Unity Catalog
connector**, verified against the upstream README (2026-07-31) and cross-
checked against `docs.briefer.cloud/product/data-sources.md`. There is no way
to add a native "Databricks" data source in the UI, no Query block that talks
to it, and no native SQL-block templating (`{{ var }}`) against it either --
those all require a first-class data-source registration Briefer doesn't
have for this warehouse.

**The work-around**: every query against `lakehouse.gold`/`lakehouse.dq`
goes through a **Python block**, using `databricks-sql-connector` directly,
wrapped in `edu_lakehouse.py` so report authors get:

```python
from edu_lakehouse import gold, dq, sql

df = gold("mart_metrics_overall")
df = dq("check_results", limit=100)
df = sql("SELECT ... WHERE academic_year = :year", year="2026")
```

instead of hand-rolling a `databricks.sql.connect(...)` call in every block.
This is baked into the jupyter runtime's image (see
`jupyter-image/Dockerfile`) so it's available with no per-notebook setup.

**What this costs, concretely, vs. a native connector (e.g. Superset's)**:

- No point-and-click "pick a table, pick a column" dataset builder --
  authors write SQL (or pandas) by hand, in Python blocks, every time.
- No native SQL-block `{{ input_variable }}` templating against Databricks
  (that only works for Briefer's registered data sources) -- filters are
  wired by reading the input variable directly in Python and passing it as a
  bound parameter to `sql()` instead (see `content/02_dataapp_filters.py`).
  Functionally equivalent, just one layer less "no-code."
- No Briefer-native schema explorer / autocomplete against `lakehouse.*` --
  authors need to already know (or look up) table/column names. This
  directory's block files double as a worked reference for the gold/dq
  schema in the meantime.
- The connection credential (a Databricks PAT, KV-backed) lives in the
  jupyter runtime's environment, not behind Briefer's own data-source
  credential vault/rotation UI -- rotation is an infra-side (Key Vault +
  Container App secret) operation, not a Briefer-UI one.

None of this blocks the deliverable -- Notion-style reports, dashboards, and
filtered data-apps all work fine with query logic living in Python blocks
instead of native data-source bindings -- it is simply a materially
different authoring experience than a tool with a real Databricks connector
(Lightdash, Superset), and worth knowing going into a bake-off between the
four UI streams.

## The AGPLv3 implication

Briefer's self-hosted edition is licensed
[AGPLv3](https://github.com/briefercloud/briefer/blob/main/LICENSE)
(confirmed from the upstream README: "Briefer's open-source offering is
licensed under the AGPLv3 license"; the cloud/hosted product is a separate,
proprietary offering). AGPLv3's defining clause (17 U.S.C.-relevant
copyleft, network-use trigger) means: **if this deployment's Briefer
images were modified and offered as a network service to users outside this
organization, the modified source must be made available to those users**
-- the "SaaS loophole" that plain GPL leaves open is closed by AGPL's
Section 13. Two things follow for this repo:

1. `jupyter-image/Dockerfile` here IS a modification (adds
   `databricks-sql-connector` + `edu_lakehouse.py` on top of
   `briefercloud/briefer-jupyter`) offered as a network service to whoever
   this Container App is exposed to. Internally-only (VNet-internal ingress,
   this stream's default) or to your own org's employees, AGPL's
   network-copyleft trigger is a non-issue in most readings (no "third
   party" is being served). **If `briefer_ingress_external` is ever flipped
   to `true` for anyone outside the org**, this Dockerfile (and any other
   Briefer-side customization) should be published somewhere reachable by
   those users, to stay clean on the license.
2. This is a genuinely different posture than every other tool in this
   platform (dbt Core: Apache 2.0; Trino: Apache 2.0; Superset: Apache 2.0;
   OpenMetadata: Apache 2.0) -- Briefer is the one AGPLv3 dependency in the
   whole stack. Worth flagging explicitly in any go/no-go decision, not
   just noting in passing.

## Maintenance risk (a finding, not a guess)

Docker Hub shows **no image pushes for any of the four `briefercloud/*`
repositories (`briefer-web`, `briefer-api`, `briefer-jupyter`, `briefer-ai`)
since March 2025** (checked live via the Docker Hub API, 2026-07-31 --
newest tags across all four: `v0.0.111`/`v0.0.112`). This is consistent with
[Briefer's 2025 acquisition by
Resend](https://github.com/briefercloud/briefer) -- multiple secondary
sources describe the open-source project as effectively frozen post-
acquisition. Treat this deployment as a **snapshot of a project that may not
receive further security patches**, not an actively maintained dependency --
appropriate for this bake-off/demo, a real risk factor if Briefer were
chosen as the production BI tool.

## Layout

```
reporting/briefer/
  edu_lakehouse.py            # the one-liner Databricks helper (gold/dq/sql)
  validate_connectivity.py    # read-only live smoke test (used for docs/validation/ evidence)
  pyproject.toml, uv.lock     # uv project (databricks-sql-connector only)
  jupyter-image/Dockerfile    # derived briefer-jupyter image (bakes in edu_lakehouse.py)
  content/                    # block source for each deliverable (see below)
  CLICKPATH.md                # exact numbered UI steps to paste content/ back into Briefer
```

## Content (`content/`)

No export/import exists for Briefer notebook/dashboard content (open
upstream request,
[briefercloud/briefer#55](https://github.com/briefercloud/briefer/issues/55))
-- these files are the versioned *source* for each Python block, live-
verified against the real warehouse (every query in every file below was
actually run against `lakehouse.gold`/`lakehouse.dq` while authoring this,
not just written from the schema). `CLICKPATH.md` has the exact paste-in
sequence, including native Visualization-block configuration (chart type,
x/y fields) that has no code representation to version.

| File | Deliverable |
|---|---|
| `00_report_executive_summary.py` | Notion-style report: 4 KPIs, national attendance trend, district comparison |
| `01_dashboard_attendance_operations.py` | Interactive dashboard: daily trend by district, chronic absenteeism, school comparison table, school-type breakdown |
| `02_dataapp_filters.py` | Data-app: chained district -> school dropdown + academic-year dropdown, filtered attendance trend |
| `03_intervention_impact_stub.py` | The showcase (`gold.mart_intervention_impact`, frozen signature in `docs/plans/phase-next.md`). **Stubbed** -- the mart didn't exist on this branch as of 2026-07-31 (Stream B pending); the block degrades to an empty-but-correctly-shaped dataframe (live-verified: catches the real `TABLE_OR_VIEW_NOT_FOUND` from Databricks) rather than crashing, and needs no edits once Stream B lands -- just re-run. |

## Running things locally

```bash
cd reporting/briefer
uv sync
az login   # if not already authenticated -- AAD token stands in for a PAT for read-only checks
uv run python validate_connectivity.py
uv run ruff check .
```

## Unverified / known gaps

1. **Everything Briefer-UI-side** (whether `{{ }}` interpolation works in
   Markdown blocks, exact Input-block dropdown-population UI, Dashboard
   drag-and-drop behavior, sharing/publish flow) -- there is no live Briefer
   instance in this environment (no `tofu apply`, per the global rule). Every
   UI-side claim in `CLICKPATH.md` is sourced from `docs.briefer.cloud`
   fetched live on 2026-07-31, not from hands-on testing; flagged inline
   wherever the docs didn't say enough to be sure.
2. **`PYTHON_ALLOWED_LIBRARIES`** enforcement (UI hint vs. real sandbox) --
   see `infra/azure/modules/briefer-runtime/README.md`.
3. **api <-> jupyter cross-Container-App wiring**
   (`JUPYTER_PROTOCOL=https`) -- verified against Briefer's own source, not
   against a live deployment. See the module README for the fallback if it
   doesn't hold.
4. Everything under `content/` and `edu_lakehouse.py`/`validate_connectivity.py`
   itself, by contrast, **is** live-verified (real queries, real errors,
   real column names) -- see
   `docs/validation/briefer-databricks-connectivity.md`.
