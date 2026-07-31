# Phase-Next Stream F -- Superset, polished + expanded

Scope: `docs/plans/phase-next.md`, "Stream F -- Superset, polished + expanded"
(part of "Streams C-F -- four BI front-ends"). Branch `feat/ui-superset-polish`,
built in an isolated git worktree off `main`. Only `reporting/superset/`,
`infra/local/k8s/base/superset/`, and this report were touched -- no dbt, no
`tofu apply`, no live mutation of the shared `ca-edu-dev-eus-01-superset`
Container App.

This report is a condensed pointer; the full writeup (what changed, exactly
what was validated and how, and everything still unverified) lives in
`reporting/superset/README.md`'s "Stream F -- Intervention Impact + richer
chart variety + theme" section, appended in this same commit -- read that for
detail. This file exists to match the existing `docs/validation/agent-reports/`
naming convention for the orchestrator's bake-off.

## Summary

| | Before (slice H baseline) | After (this branch) |
|---|---|---|
| Databases | 1 (2 variant files, 1 shared uuid) | unchanged |
| Datasets | 16 | 17 (+`mart_intervention_impact`, pending Stream B) |
| Charts | 16 | 24 (+5 Intervention Impact, +2 pie, +1 gauge) |
| Dashboards | 3 | 4 (+Intervention Impact) |
| Viz types used | `big_number_total`, `echarts_timeseries_bar`, `echarts_timeseries_line`, `table` | + `pie`, `gauge_chart` |

New dashboard: **Intervention Impact** (slug `intervention-impact`), built
against the frozen `gold.mart_intervention_impact` signature in
`docs/plans/phase-next.md`'s "SHARED INTERFACE" section. A Markdown tile on
the dashboard itself says "PENDING STREAM B" -- **live-confirmed 31 Jul 2026**
via the Databricks SQL Statement Execution API (`SHOW TABLES IN
lakehouse.gold`) that the table genuinely does not exist yet, not an
assumption.

Richer chart variety added to the existing 3 dashboards: a donut pie
(enrollment share by district, Executive Overview), a gauge (national
attendance rate with 85/95% bands, Executive Overview), and a donut pie
(check status mix, Data Quality -- **live-confirmed real data present**:
`warn=7, pass=192, success=27`).

Theme: all 4 dashboards get `color_scheme: supersetColors` + a shared `css`
polish block (asset-as-code, no server change needed). Additionally,
`infra/local/k8s/base/superset/image/superset_config.py` (Azure image) and
`.../configmap.yaml` (local kind) both gained `APP_NAME`, `LOGO_TOOLTIP`,
`LOGO_RIGHT_TEXT`, and a `THEME_OVERRIDES` dict (indigo/teal/slate palette) --
this half requires an operator image rebuild + Container App revision restart
to reach Azure (documented exact command in the README); it does **not**
apply via `import_assets.py`.

Rough edge fixed: `import_assets.py` had a shebang but wasn't executable
(ruff `EXE001`) -- `chmod +x`'d.

## Validation performed (offline / read-only, no `dbt build`, no live import)

1. `yaml.safe_load` over all 47 asset files -- 0 errors.
2. A referential-integrity script (uuid uniqueness, chart-to-dataset
   column/metric resolution, dashboard-tile-to-chart resolution,
   `chartsInScope` vs. position-tree agreement, native-filter target
   resolution) across all 2 databases / 17 datasets / 24 charts / 4
   dashboards -- 0 errors.
3. `import_assets.py`'s `build_zip()` exercised directly for both the
   `trino` and `databricks` DB variants -- 47 entries each, zip integrity
   clean, exactly one database file per variant, all new files present.
4. **Live read-only queries against the real warehouse**
   (`adb-7405615494492878.18.azuredatabricks.net`, warehouse
   `e62e2fe023b9a49b`), authenticated via
   `az account get-access-token --resource 2ff814a6-3304-4ab8-85cb-cd0e6f879c1d`
   and the SQL Statement Execution API: confirmed `mart_intervention_impact`
   absent from `gold`; confirmed `dim_district` / `mart_metrics_attendance_district`
   / `mart_metrics_overall` schemas still match their (unchanged) dataset
   YAMLs; confirmed all 4 `dq.*` tables now exist and `check_results` has
   real rows. No writes.
5. Every new `pie`/`gauge_chart` params key and the `THEME_OVERRIDES` shape
   cross-checked against the actual `apache/superset` source at the pinned
   `4.1.2` tag via `gh api repos/apache/superset/contents/...?ref=4.1.2` --
   not guessed from memory (unlike some of slice H's best-effort blocks,
   which predate this level of source cross-checking being available/used).
6. `uvx ruff check` clean on `import_assets.py` and both
   `superset_config.py` files.

## Operator commands

**Import the asset bundle** (not run against the live shared instance by
this branch -- constraint in the plan):

```bash
cd reporting/superset
SUPERSET_URL=https://<ca-edu-dev-eus-01-superset FQDN> \
SUPERSET_DB_VARIANT=databricks \
SUPERSET_ADMIN_PASSWORD=$(az keyvault secret show --vault-name kv-edu-dev-eus-01 \
    --name ca-edu-dev-eus-01-superset-admin-password --query value -o tsv) \
uv run python import_assets.py
```

**Apply the theme** (also not run -- requires an image rebuild + Azure
Container App revision restart, a mutation of the shared live service):

```bash
# from infra/local/k8s/base/superset/image/
docker build -t <ACR login server>/superset:4.1.2-3 .
docker push <ACR login server>/superset:4.1.2-3
az containerapp update --name ca-edu-dev-eus-01-superset \
    --resource-group <rg> --image <ACR login server>/superset:4.1.2-3
```

## Unverified

- Everything about `intervention_impact`'s actual rendered output (no data
  yet -- Stream B pending).
- The dashboard-level Markdown tile's exact schema (hand-authored from the
  standard component family, not from a live export).
- `gauge_chart` end-to-end rendering (params keys confirmed real; never
  actually opened in a running Superset).
- `THEME_OVERRIDES`' visual effect (confirmed correctly-shaped; never
  rendered -- needs the operator rebuild/redeploy step above).
- The live `POST /api/v1/assets/import/` call itself against the running
  Container App (not run, per constraints).

See `reporting/superset/README.md` for full detail on every point above.
