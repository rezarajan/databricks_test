# edu-quality

Data-quality results loader for the edu data platform.

Reads dbt artifacts (`manifest.json`, `run_results.json`, and optionally
`sources.json` from `dbt source freshness`) produced by `transform/dbt/` and
loads them into the `lakehouse.dq` schema, per
`platform/contracts/platform-contract.md`:

- `dq.check_results` -- one row per executed model/test result.
- `dq.asset_freshness` -- one row per monitored source table (when
  `sources.json` is present).
- `dq.run_summary` -- one row per invocation with pass/warn/fail/skip totals.

No dbt dependency: artifacts are parsed as plain JSON.

## Engines

`EDU_QUALITY_ENGINE` selects the write target (default `trino`, so the local
stack is unaffected unless set explicitly):

- `trino` (default) -- local kind stack, `lakehouse` Iceberg catalog via
  Lakekeeper. No authentication.
- `databricks` -- Azure Databricks SQL warehouse, `lakehouse` Unity Catalog
  managed Delta tables. Reuses the same env vars as the dbt `databricks`
  target (`transform/dbt/profiles.yml`) for consistency: `DBT_DATABRICKS_HOST`
  (bare host, no `https://`), `DBT_DATABRICKS_HTTP_PATH`,
  `DBT_DATABRICKS_TOKEN`. Catalog defaults to `lakehouse`, overridable via
  `EDU_QUALITY_CATALOG`.

Both engines expose the identical `connect`/`ensure_schema`/`ensure_tables`/
`replace_invocation` surface (`trino_loader.py` / `databricks_loader.py`),
mirroring the `Sink` protocol split in `ingestion/cdc`; `runner.py` dispatches
on the type of the resolved config, so adding an engine means adding one
`_LOADERS` entry.

Databricks DDL uses `string` instead of Trino's bare `varchar` (Databricks
rejects `varchar` with no length: `DATATYPE_MISSING_SIZE`), and binds
parameters with `databricks-sql-connector`'s default `named` (`:col`)
paramstyle rather than Trino's positional `?`.

## Usage

```
uv run edu-quality load [--target-dir ../transform/dbt/target]
```

Loading always exits 0 (even when dbt tests failed) -- persisting the results
is the job, not judging them. Environment variables (defaults in
parentheses): `TRINO_HOST` (localhost), `TRINO_PORT` (8080), `TRINO_USER`
(dbt), `TRINO_CATALOG` (lakehouse) for the `trino` engine; `DBT_DATABRICKS_HOST`,
`DBT_DATABRICKS_HTTP_PATH`, `DBT_DATABRICKS_TOKEN` (required, no defaults),
`EDU_QUALITY_CATALOG` (lakehouse) for the `databricks` engine.

## Tests

```
uv run pytest
uv run ruff check .
```

Unit tests use small fixture `manifest.json`/`run_results.json`/`sources.json`
files under `tests/fixtures/` and never touch Trino or Databricks -- the
Databricks loader is tested against a mocked `databricks-sql-connector`
cursor (`tests/test_databricks_loader.py`).
