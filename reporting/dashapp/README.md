# edu-dashapp — bespoke DaisyUI analytics front-end [RETIRED]

> **RETIRED 2026-08-06 (post-bake-off decision).** The Container App
> (`ca-edu-dev-eus-01-dashapp`) has been destroyed and the tofu module
> unwired from `infra/azure/envs/dev`. Rationale: the live bake-off showed
> better off-the-shelf solutions — Lightdash (the production-promotion
> candidate) and Briefer — that deliver the same dashboards plus governed
> self-serve exploration without the cost of hand-rolling and maintaining a
> bespoke BI frontend (its own auth, filters, chart code, SSR/data plumbing,
> and security review burden). Code and the `dashapp-runtime` module are
> kept for reference only.

Stream E of `docs/plans/phase-next.md`. A hand-built **Next.js 16 (App
Router) + Tailwind CSS v4 + DaisyUI 5** dashboard over the shared Databricks
lakehouse (`lakehouse.gold` marts + `lakehouse.dq` quality tables), deployed
as its own Azure Container App (`ca-edu-dev-eus-01-dashapp`).

The headline is **design control + security**, not self-serve exploration —
see "Trade-off" below.

## Dashboards

| Route | Content |
|---|---|
| `/executive` | System-wide KPIs, attendance + assessment by district, year-over-year trend |
| `/attendance` | Monthly attendance trend, chronic-absenteeism by school, full school table |
| `/quality` | Latest dbt test run breakdown, injected-vs-found defect counts, failing checks, source freshness |
| `/intervention` | `gold.mart_intervention_impact` diff-in-differences showcase (treated vs. control). **Stubbed against the frozen mart signature** in `docs/plans/phase-next.md` until Stream B lands the table — the page detects a missing table and renders a "pending" banner instead of erroring. |

All four share one filter bar (academic year / district / school) that
drives every chart via URL search params (`?year=2025&district=1&school=3`)
— shareable/bookmarkable URLs, no client-side data-fetching library needed.

## How the server-side query proxy works (no token in the browser)

```
Browser  ──navigation only──▶  Next.js Server Component (app/*/page.tsx)
                                        │
                                        ▼
                          lib/queries.ts  (the allow-list)
                     one of ~16 literal, fully-qualified SQL
                     statements against lakehouse.gold.* / lakehouse.dq.*
                     only — filter values bound as named parameters
                     (:year, :district_id, :school_id), never concatenated
                                        │
                                        ▼
                          lib/databricks.ts  ("server-only")
                     reads DATABRICKS_TOKEN from process.env, calls the
                     Databricks SQL Statement Execution API, returns typed
                     rows
                                        │
                                        ▼
                Databricks serverless SQL warehouse (lakehouse.gold/dq)
```

Key properties:

- **`lib/databricks.ts` is marked `import "server-only"`** — a Next.js
  build-time guard. Importing it (even transitively) from a file that ends
  up in the client bundle fails `next build`, not just a lint warning.
- **There is no client-callable query API.** Filters are plain `<select>`
  elements that push a new URL; Next.js re-runs the page's Server Component
  with the new `searchParams`, which re-calls the typed functions in
  `lib/queries.ts` directly (a normal server-side function call — no HTTP
  hop, no JSON body the browser controls). A browser can change `?year=`,
  `?district=`, `?school=` — each is validated by a `zod` schema (`^\d{4}$`,
  `^\d+$`) before being bound as a Databricks statement parameter — but it
  can never submit SQL, a table name, or a new query shape.
- **The allow-list is a finite set of literal SQL strings** in
  `lib/queries.ts`. Every one is scoped to `lakehouse.gold.*` /
  `lakehouse.dq.*`. Optional filters use `(:param IS NULL OR col = :param)`
  — one static statement handles "all" and "one specific value" without any
  string concatenation.
- **`/api/health`** is the only route under `app/api/` and deliberately
  never touches Databricks (a warehouse hiccup shouldn't flip container
  health and trigger a restart loop).
- Verified against the live warehouse: see
  `docs/validation/stream-e-dashapp.md`.

## Trade-off (read this before pitching it as "the" UI)

**Total design control, cheapest hosting (one small Container App, no app
database) — at the cost of zero user self-serve.** A business user cannot
create a new metric, chart, or filter without a developer touching
`lib/queries.ts` and shipping a new build. Compare to Lightdash (Stream C,
dbt-native semantic layer end users can explore) or Superset (Stream F,
drag-and-drop chart builder). This app is the right choice when you want a
polished, opinionated, fast dashboard and are comfortable owning every query
in code — not when the org needs ad-hoc exploration.

## Local development

```bash
cd reporting/dashapp
npm install
cp .env.example .env.local   # fill in DATABRICKS_TOKEN for local testing
npm run dev                   # http://localhost:3000
```

`DATABRICKS_TOKEN` for local dev can be a short-lived AAD access token:
`az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d --query accessToken -o tsv`.

## Build

```bash
npm run build   # next build --standalone; verified locally, see docs/validation/
```

## Deploy (operator)

Image build + push (ACR, from a host with `az acr login` access — the
registry's public endpoint must be bootstrap-open, mirroring the Superset
image push flow):

```bash
cd reporting/dashapp
az acr login --name <acr_name>
docker build -t <acr_login_server>/dashapp:0.1.0 .
docker push <acr_login_server>/dashapp:0.1.0
```

IaC (author + validate only — do **NOT** apply from this branch, shared
state):

```bash
cd infra/azure/envs/dev
tofu fmt -recursive ..
tofu init -backend=false
tofu validate
# Central orchestrator only, once this branch is merged:
#   tofu apply -var-file=dev.tfvars
```

The Container App reads `var.dashapp_image_tag` (default `0.1.0`) — bump it
in `dev.tfvars` alongside the pushed tag.

## PRODUCTION note (token)

`DATABRICKS_TOKEN` is a Key Vault-backed personal access token for this demo
(see `infra/azure/modules/dashapp-runtime/README.md`). Production should
mint a short-lived OAuth token via client-credentials grant against the
runner service principal (appId `333ec9ea-6c95-49e0-ad0e-336ba0f89819`)
instead of a long-lived PAT — swap the token-acquisition code in
`lib/databricks.ts`'s `authHeader()`; the REST call shape is unchanged.
