# edu-quality

Data-quality results loader for the edu data platform.

Reads dbt artifacts (`manifest.json`, `run_results.json`, and optionally
`sources.json` from `dbt source freshness`) produced by `transform/dbt/` and
loads them into the `lakehouse.dq` Iceberg schema via Trino, per
`platform/contracts/platform-contract.md`:

- `dq.check_results` -- one row per executed model/test result.
- `dq.asset_freshness` -- one row per monitored source table (when
  `sources.json` is present).
- `dq.run_summary` -- one row per invocation with pass/warn/fail/skip totals.

No dbt dependency: artifacts are parsed as plain JSON.

## Usage

```
uv run edu-quality load [--target-dir ../transform/dbt/target]
```

Loading always exits 0 (even when dbt tests failed) -- persisting the results
is the job, not judging them. Environment variables (defaults in
parentheses): `TRINO_HOST` (localhost), `TRINO_PORT` (8080), `TRINO_USER`
(dbt), `TRINO_CATALOG` (lakehouse).

## Tests

```
uv run pytest
uv run ruff check .
```

Unit tests use small fixture `manifest.json`/`run_results.json`/`sources.json`
files under `tests/fixtures/` and never touch Trino.
