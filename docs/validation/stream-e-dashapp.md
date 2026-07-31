# Stream E — DaisyUI dashapp: validation evidence

Branch `feat/ui-daisyui`. Date: 2026-07-31.

## 1. Live Databricks REST proof (SQL Statement Execution API)

Auth: `az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`
(AAD user token, same credential class the KV-stored PAT stands in for
locally). Warehouse `e62e2fe023b9a49b`, endpoint
`https://adb-7405615494492878.18.azuredatabricks.net/api/2.0/sql/statements`.

### Schema discovery (used to design `lib/queries.ts`)

`SHOW TABLES IN lakehouse.gold` → 16 tables: `agg_assessment_school`,
`agg_attendance_{district,school,grade}_daily`, `dim_{class,date,district,
school,student}`, `fct_{assessment_result,attendance,enrollment}`,
`mart_metrics_attendance_{district,school}`, `mart_metrics_overall`,
`mart_student_participation`. **No `mart_intervention_impact` yet** —
confirms it is genuinely pending Stream B; `/intervention` renders its
pending-banner path for real, not a hypothetical.

`SHOW TABLES IN lakehouse.dq` → `asset_freshness`, `check_results`,
`dq_source_defect_summary`, `run_summary`.

Full column lists for every gold/dq table were pulled via `DESCRIBE
lakehouse.<schema>.<table>` and used verbatim to type `lib/queries.ts`'s
row shapes (e.g. `mart_metrics_overall`: academic_year, enrolled_count,
present_count, absent_count, attendance_rate, chronic_absentee_rate,
assessment_participation_rate, avg_assessment_pct).

### Parameterized query proof (the exact mechanism `lib/databricks.ts` uses)

Unfiltered:
```json
{"statement":"SELECT * FROM lakehouse.gold.mart_metrics_overall WHERE academic_year = :ay LIMIT 5",
 "parameters":[{"name":"ay","value":"2025","type":"STRING"}]}
→ 200 SUCCEEDED, 1 row:
["2025","1200","163666","6698","0.9516073702387944","0.08166666666666667","0.8466666666666667","0.6434039249999999"]
```

Bound BIGINT + join:
```json
{"statement":"SELECT d.district_id, d.district_name, m.attendance_rate FROM lakehouse.gold.mart_metrics_attendance_district m JOIN lakehouse.gold.dim_district d ON d.district_id = m.district_id WHERE m.academic_year = :ay AND m.district_id = :did",
 "parameters":[{"name":"ay","value":"2025","type":"STRING"},{"name":"did","value":"1","type":"BIGINT"}]}
→ 200 SUCCEEDED: ["1","East District","0.9462476878358144"]
```

Nullable-parameter optional-filter pattern (the actual shape every
`lib/queries.ts` statement uses for "all" vs. "one" filters):
```json
{"statement":"SELECT district_id, district_name FROM lakehouse.gold.dim_district WHERE (:did IS NULL OR district_id = :did) ORDER BY district_name",
 "parameters":[{"name":"did","value":null,"type":"BIGINT"}]}
→ 200 SUCCEEDED, all 3 districts returned (East/West/South) — confirms NULL-bound
  parameters correctly fall through to "no filter" without any dynamic SQL text.
```

Latest `dq.run_summary` row (used by the Data Quality dashboard):
```
invocation_id=9168fe7f-c539-47d7-99ae-89670752a808
run_started_at=2026-07-31T14:16:07.905683Z
total=226 passed=219 warned=7 failed=0 skipped=0 models_built=27 models_failed=0
```

Data volume in the warehouse at validation time: 2 academic years (2025,
2026), 3 districts, 12 schools — small enough that every dashboard query
returns well inside the 30s `wait_timeout`.

## 2. App build

```
$ cd reporting/dashapp && npm install && npm run build
```

```
▲ Next.js 16.2.12 (Turbopack)
✓ Compiled successfully in 2.1s
  Running TypeScript ...
  Finished TypeScript in 1683ms ...
✓ Generating static pages using 9 workers (4/4)

Route (app)
┌ ○ /
├ ○ /_not-found
├ ƒ /api/health
├ ƒ /attendance
├ ƒ /executive
├ ƒ /intervention
└ ƒ /quality
```

All 4 dashboards + the redirect root build clean; `npx tsc --noEmit` and
`npm run lint` (ESLint flat config via `eslint-config-next`) are both clean.
Pages are `export const dynamic = "force-dynamic"` explicitly (not left to
implicit `searchParams`-detection) so Databricks is never called at build
time — no env vars/secrets required to build, confirmed by a clean build
with **no** `.env.local` present.

**Two real bugs were found and fixed by actually running the built app**,
not just type-checking:

1. `2026`'s `avg_assessment_pct` is `NULL` in the live warehouse (no
   assessment data yet for that year) — an unguarded `.toFixed()` call in
   `app/executive/page.tsx` crashed with `TypeError: Cannot read properties
   of null`. Fixed by routing every numeric render through the null-safe
   `pct()`/`pctPoints()` helpers in `lib/format.ts`.
2. Passing inline arrow functions (`valueFormat={(v) => ...}`,
   `statusFor={(r) => ...}`) as props from a Server Component (`app/*/page.tsx`)
   into a `"use client"` chart component crashes at request time: *"Functions
   cannot be passed directly to Client Components."* Fixed by replacing
   formatter callbacks with a `ValueFormat` string enum resolved inside the
   client component (`lib/chartFormat.ts`), and by precomputing per-row
   `tone` as a plain data field (in the Server Component, where the
   classification logic lives) instead of passing a `statusFor` callback —
   see `BarCompareChart`'s `toneKey` prop.

## 3. End-to-end run against the live warehouse (`node .next/standalone/server.js`)

Ran the actual standalone production server (the same artifact the Docker
image ships) with `DATABRICKS_TOKEN` set to a fresh AAD access token, hitting
the real warehouse:

| Request | Result |
|---|---|
| `GET /api/health` | `200 ok` |
| `GET /executive` (no filters) | `200`, headline stat tile shows `989` enrolled / `2026` (the latest year) — real warehouse data |
| `GET /executive` avg. assessment score for 2026 | renders `—` (not a crash) — the null-guard fix, verified live |
| `GET /attendance?year=2025&district=1&school=3` | `200`, "No rows." — **correct**: school 3 belongs to district 3, not 1 (verified independently via `DESCRIBE`/`SELECT`), so the over-constrained filter combination correctly yields zero rows rather than silently dropping one filter |
| `GET /attendance?year=2025&district=3&school=3` | `200`, table shows "South Primary School 3" / "South District" — the matching combination returns the right row |
| `GET /quality` | `200`, "Latest run pass rate" tile renders `97%` from the real `dq.run_summary` row |
| `GET /intervention` | `200`, renders the pending-banner path for real (`gold.mart_intervention_impact does not exist yet ... pending Stream B`) — this is the actual warehouse responding `TABLE_OR_VIEW_NOT_FOUND`, not a simulated state |

Client-bundle leak check after build:
```
$ grep -rl "DATABRICKS_TOKEN\|lakehouse.gold\|lakehouse.dq" .next/static/
(no matches)
```

## 4. Server-side token confirmation

- `lib/databricks.ts` is the only file that reads `process.env.DATABRICKS_TOKEN`,
  and starts with `import "server-only"` — Next.js fails the build if this
  module is ever imported from a Client Component (`"use client"`) or ends
  up in a browser bundle.
- No route under `app/api/` accepts a query/statement from the client;
  `app/api/health/route.ts` is the only API route and returns a static
  `"ok"`.
- Dashboard filters are `<select>` elements in `components/FilterBar.tsx`
  ("use client") that call `router.push()` with new URL search params —
  they do not fetch data themselves. Data only ever comes from the Server
  Component tree re-rendering with new `searchParams`, calling
  `lib/queries.ts` functions directly (in-process function call, not a
  network request the browser can intercept or replay with different
  arguments).
- Inspecting the client bundle: grep for `DATABRICKS_TOKEN` / the literal
  SQL strings in `.next/static/**/*.js` after `next build` returns no
  matches (see build log).

## 5. IaC validation

```
$ tofu fmt -check -recursive infra/azure   # clean
$ cd infra/azure/envs/dev && tofu init -backend=false && tofu validate
Success! The configuration is valid.
```

`infra/azure/modules/dashapp-runtime/` (new) validates as part of the
`envs/dev` composition alongside every pre-existing module; no `tofu apply`
was run (shared state, per the global rules).

## 6. Known ecosystem friction (not a dashapp bug)

- `typescript`, pinned to `6.0.3` rather than the actual latest (`7.0.2`):
  `typescript-eslint@8.65.0` (pulled in by `eslint-config-next@16.2.12`)
  declares `peerDependencies.typescript: ">=4.8.4 <6.1.0"` — TS 7 isn't
  supported by the TS-ESLint tooling yet. Confirmed by an `npm install`
  resolver livelock when TS was pinned to a nonexistent `5.7.9` (a
  transcription slip during dependency research) and again when pinned to
  the real latest `7.0.2`.
- `eslint`, pinned to `9.39.5` rather than the actual latest (`10.8.0`):
  `eslint-config-next@16.2.12`'s bundled `eslint-plugin-react` calls the
  ESLint 8/9-era `context.getFilename()` API, which ESLint 10 removed —
  `npm run lint` crashed with `contextOrFilename.getFilename is not a
  function` on ESLint 10.8.0. 9.39.5 is lint-clean.
- `npm audit` reports 3 high-severity advisories, all in `postcss`/`sharp`
  versions bundled **inside `next`'s own dependency tree** (Next's internal
  build tooling), not a version this project chooses directly — no fix
  available short of downgrading Next itself to a much older major.

## 7. Docker image: build + run + no-secrets-baked-in proof

```
$ docker build -t edu-dashapp:test .
...
Successfully built fe29175dee13
Successfully tagged edu-dashapp:test
```

Ran it exactly like the Container App will (`DATABRICKS_TOKEN` injected as a
runtime env var, nothing in the image):

```
$ docker run -d -p 3312:8080 \
    -e DATABRICKS_HOST=adb-7405615494492878.18.azuredatabricks.net \
    -e DATABRICKS_WAREHOUSE_ID=e62e2fe023b9a49b \
    -e DATABRICKS_CATALOG=lakehouse \
    -e DATABRICKS_TOKEN=<AAD token> \
    edu-dashapp:test

GET /api/health  -> 200
GET /executive   -> 200
GET /quality     -> 200
```

No-secrets-in-image check: `docker history --no-trunc edu-dashapp:test |
grep -i token` → no matches (the token only exists as a container **runtime**
env var injected at `docker run`/Container Apps `secret` time — exactly what
`infra/azure/modules/dashapp-runtime` wires via the Key Vault secret ref, and
never appears in any image layer).

## 8. What's unverified

- **`gold.mart_intervention_impact` has no real data** (Stream B pending) —
  the `/intervention` page's pending-banner path was exercised live (the
  query genuinely 404s against the real warehouse today), but the
  populated-data rendering path (real treated/control rows, the diff-in-diff
  line/bar charts with actual values) has not been visually verified and
  won't be until Stream B ships the mart.
- **Container App was not deployed to Azure** (no `tofu apply` per the
  shared-state rule) — the image build/run and the `tofu validate` above
  cover the app and the IaC syntax independently, but the two have not been
  exercised together as a deployed Container App (KV secret ref resolving
  through the real user-assigned identity, ACR pull over the private
  endpoint, ingress FQDN). The operator's `tofu apply` is the first time
  that full path runs.
- **Image was not pushed to the real ACR** — built and run locally only.
