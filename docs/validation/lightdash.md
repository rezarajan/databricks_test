# Validation: Stream C -- Lightdash (`feat/ui-lightdash`)

Companion to `docs/validation/VALIDATION-databricks.md`. Records what was
actually run/verified for the Lightdash self-serve BI stream, and what was
not (no live Lightdash instance exists -- IaC is validate-only per
`docs/plans/phase-next.md`'s global rules; deploy is orchestrated centrally).

Date: 2026-07-31.

## 1. dbt -- `dbt parse` (local + databricks targets)

```
cd transform/dbt
DBT_PROFILES_DIR=. uv run dbt deps                       # dbt_utils 1.4.1, up to date
DBT_PROFILES_DIR=. uv run dbt parse --target local        # exit 0
DBT_DATABRICKS_HOST=... DBT_DATABRICKS_HTTP_PATH=... DBT_DATABRICKS_TOKEN=... \
  DBT_PROFILES_DIR=. uv run dbt parse --target databricks  # exit 0
```

Both exit 0, no errors. `dbt list --resource-type model` confirms the 4 new
models are picked up: `mart_intervention_impact`, `rpt_dq_check_results`,
`rpt_dq_run_summary`, `rpt_dq_asset_freshness`.

`dbt compile --target local --select mart_intervention_impact rpt_dq_check_results
rpt_dq_run_summary rpt_dq_asset_freshness` also succeeds; the compiled SQL for
`mart_intervention_impact` was inspected directly (all 13 frozen columns,
correctly typed casts, `where 1 = 0`).

Full-project summary after this branch's changes: **31 models** (was 27),
**13 sources** (was 10 -- +1 `quality` source with 3 tables), **7 exposures**
(was 3 -- +4 Lightdash dashboard exposures), **11 metrics**, **1 semantic
model** (both unchanged -- this stream did not touch the governed
`models/semantics/` semantic layer, only added Lightdash `meta:`).

**`dbt build` was intentionally NOT run** against the shared gold/dq schemas
(explicit constraint for this stream) -- only `dbt parse`/`dbt compile`.

## 2. Live read-only verification against the shared Databricks warehouse

AAD token: `az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`.
Host `adb-7405615494492878.18.azuredatabricks.net`, warehouse
`e62e2fe023b9a49b`, catalog `lakehouse`. Connected via the `databricks-sql-connector`
already vendored by `dbt-databricks` in `transform/dbt`'s `uv` venv (no new
dependency added).

Queries run (all read-only `SELECT`/`DESCRIBE`/`SHOW`):

```sql
select academic_year, enrolled_count, attendance_rate
from lakehouse.gold.mart_metrics_overall order by academic_year;
-- 2025 | 1200 | 0.9516073702387944
-- 2026 |  989 | 0.9539462291107456

select count(*) from lakehouse.gold.dim_school;    -- 12
select count(*) from lakehouse.gold.dim_district;  -- 3
show tables in lakehouse.dq;
-- asset_freshness, check_results, dq_source_defect_summary, run_summary

describe lakehouse.dq.check_results;
describe lakehouse.dq.run_summary;
describe lakehouse.dq.asset_freshness;
show tables in lakehouse.gold like '*intervention*';  -- []
select school_id, school_name, district_id from lakehouse.gold.dim_school limit 3;
select district_id, district_name from lakehouse.gold.dim_district limit 5;
```

**Findings, and what they changed:**

- The exact column names/types `transform/dbt/models/dq/_dq_sources.yml`
  declares for `dq.check_results` / `dq.run_summary` / `dq.asset_freshness`
  match the live tables **exactly** (all 13 + 9 + 7 columns, same names,
  same Databricks types `string`/`bigint`/`double`) -- 0 corrections needed.
  This also confirms the `rpt_dq_*` pass-through views' `select *` will
  produce the expected shape once actually built.
- `lakehouse.gold.mart_intervention_impact` **does not exist** on the live
  warehouse -- confirms Stream B has not landed it yet, i.e. the stub
  approach in `mart_intervention_impact.sql` is correctly load-bearing
  (nothing downstream depends on a table that doesn't exist).
- Real `academic_year` values are `2025` and `2026` (not a guessed later
  year) -- `exec_bar_district_comparison.yml`'s filter literal was corrected
  from an initial `"2027"` guess to `"2026"` (the real latest year) based on
  this query.
- `dim_school` (12 rows) / `dim_district` (3 rows) confirm real, if small,
  seeded reference data exists to join against.

## 3. Lightdash content-as-code YAML

```bash
python3 -c "import yaml,glob; [yaml.safe_load(open(f)) for f in glob.glob('reporting/lightdash/lightdash/**/*.yml', recursive=True)]"
```

All 17 chart files + 4 dashboard files parse cleanly as YAML.

**Field-ID cross-check** (custom script, not a Lightdash tool): parsed
`_marts.yml`/`_dq.yml`'s `meta.metrics`/columns into the full set of
Lightdash field IDs the dbt project would generate
(`{model}_{column}` / `{model}_{column}_{metric_key}`), then checked every
`fieldId` reference in `reporting/lightdash/lightdash/charts/*.yml`
(dimensions, metrics, `xField`/`yField`, `selectedField`, sort fields,
`tableConfig.columnOrder`) against that set.

**Result: 48/48 field references matched, 0 mismatches.**

Chart/dashboard YAML *shape* (not field references) was written against
real examples fetched from Lightdash's own `lightdash/lightdash-templates`
GitHub repo (`templates/bigquery-usage-tracking/lightdash/{charts,dashboards}/*.yml`)
-- covering `big_number`, `table`, `pie`, and `cartesian` (bar/line)
`chartConfig` shapes and the dashboard `tiles`/`filters` structure -- rather
than guessed from memory. Not round-tripped through a live `lightdash
upload`, so still marked UNTESTED (see `reporting/lightdash/README.md`).

## 4. IaC -- `tofu fmt` + `tofu validate`

```bash
export PATH="$HOME/.local/bin:$PATH"
bash scripts/tofu-validate.sh
```

```
Summary: 15 passed, 0 failed, 2 validated-via-env (of 17 targets)
  PASS  infra/azure/envs/dev
  PASS  infra/azure/modules/lightdash-runtime
  ... (13 other modules, unchanged from baseline)
  VIA-ENV  infra/azure/modules/databricks-sql
  VIA-ENV  infra/azure/modules/unity-catalog
```

(Baseline before this branch: 14 passed + 2 via-env = 16 targets. This
branch adds the `lightdash-runtime` module -> 15 passed + 2 via-env = 17
targets, 0 failures.) `tofu fmt -recursive` was run and its one
whitespace-alignment fix (`modules/naming/main.tf`) applied.

**`tofu apply` / `tofu plan` against real Azure resources was explicitly
NOT run** (shared subscription/state; out of scope for this stream per
`docs/plans/phase-next.md`'s global rules).

## 5. Not verified (and why)

- **No live Lightdash Container App.** Health-check path
  (`/api/v1/health`), `SITE_URL` computation's actual DNS resolution, and
  the entrypoint's automatic Postgres migration behavior are all documented
  assumptions from Lightdash's public docs/docker-compose reference, not
  observed against a running container.
- **`scripts/set_warehouse_connection.sh`'s exact API payload shape** is a
  best-effort reconstruction (see the script's header and
  `reporting/lightdash/README.md` point 2 under "UNTESTED").
- **Whether `lightdash upload` auto-creates a missing `spaceSlug`** (all
  content here uses `education`) -- inferred from the `lightdash-templates`
  reference repo not shipping a separate space-definition file, not
  independently confirmed.
- **The real `gold.mart_intervention_impact`** (Stream B's deliverable) --
  the Intervention Impact dashboard is schema-correct against the frozen
  signature but queries 0 rows until that branch lands.
