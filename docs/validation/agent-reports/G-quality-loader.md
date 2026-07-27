# Slice G — Data-quality results loader: report

## Summary

Built `quality/` as a uv project (`edu_quality` package, `edu-quality`
console script, Python >=3.12) implementing `edu-quality load
[--target-dir ...]` per the brief. `uv run pytest` (22 tests) and `uv run
ruff check .` are clean. Parsing logic was verified both against small
hand-crafted fixtures and directly against the **real** `transform/dbt/`
manifest.json (via `uv run dbt parse`, not modifying that project), so the
node/meta/schema/depends_on shapes it relies on are confirmed correct for the
actual project, not guessed. The live Trino write path is **UNTESTED**:
`curl localhost:8080/v1/info` refused (exit 7, Trino not up), and
`transform/dbt/target/` has no `run_results.json` yet (dbt build/test has
never run against a live warehouse), so `edu-quality load` correctly stops
at `FileNotFoundError: run_results.json not found` when pointed at the real
target dir — confirmed by actually running it.

## Deliverables

* `quality/pyproject.toml` — pinned deps: `trino==0.338.0`; optional extra
  `pyarrow==19.0.1` (declared but not required — no dbt dependency, artifacts
  are read as plain JSON). Dev deps: pytest, ruff (same `select = ["E", "F",
  "I", "UP", "B", "SIM"]` convention as `datagen/` and `ingestion/cdc/`).
* `quality/src/edu_quality/`:
  * `artifacts.py` — pure parsing logic (no Trino/dbt import), fully
    unit-testable:
    * `ManifestIndex` — lookup over manifest `nodes` + `sources`;
      `model_refs()` (comma-joined dependency names for tests, own name for
      model/source rows), `owner_for()` (node's own `meta.owner`, else
      inherited from the first model/source dependency — generic dbt tests
      carry no meta of their own, confirmed against the real manifest),
      `layer_for()` (schema→layer map `bronze→bronze-source,
      silver→silver, gold→gold, dq→dq`; tests always materialize into
      `dbt_test__audit` so their layer is derived recursively from what they
      depend on instead).
    * `build_check_result()` / `load_check_results()` — one `CheckResult` per
      `run_results.json` entry, joined against the manifest. Unresolvable
      `unique_id`s fall back to a stand-in node rather than crashing.
    * `load_asset_freshness()` — parses `sources.json` (dbt "sources" v3
      artifact from `dbt source freshness`); handles both the normal
      `SourceFreshnessOutput` shape and the error-only
      `SourceFreshnessRuntimeError` shape (no `max_loaded_at`/age fields).
    * `build_run_summary()` — total/passed/warned/failed/skipped across all
      rows, `models_built`/`models_failed` restricted to `resource_type ==
      "model"`. Status vocab (`success/pass/partial success`,
      `warn`, `fail/error/runtime error`, `skipped`) taken from
      `dbt.artifacts.schemas.results.NodeStatus/TestStatus/FreshnessStatus`
      in the installed `dbt-core` (1.9.10), not guessed.
  * `trino_loader.py` — all Trino I/O: `connect()`, `ensure_schema()`
    (`CREATE SCHEMA IF NOT EXISTS {catalog}.dq`), `ensure_tables()` (`CREATE
    TABLE IF NOT EXISTS` for `check_results`/`asset_freshness`/
    `run_summary` with exactly the brief's column lists), `replace_invocation()`
    (`DELETE ... WHERE invocation_id = ?` then `executemany` INSERT — makes
    re-running the loader for the same dbt invocation idempotent, per the
    brief).
  * `runner.py` — orchestration: `parse_artifacts()` (pure, used directly by
    tests) reads `manifest.json` + `run_results.json` (required) and
    `sources.json` (optional) from `--target-dir`; `run_load()` adds the
    Trino connection/write step and returns a `LoadReport`.
  * `cli.py` — argparse `edu-quality load [--target-dir]`; env vars
    `TRINO_HOST`/`TRINO_PORT`/`TRINO_USER`/`TRINO_CATALOG` (defaults
    localhost/8080/dbt/lakehouse per platform-contract.md, read in
    `config.py`); prints an invocation/run_summary/rows-written table;
    **always returns 0** once the load itself succeeds — failed dbt
    tests/models are data, not loader errors.
* `quality/tests/` — 22 pytest cases, no Trino/dbt import needed:
  * `test_artifacts.py` — model rows (silver/gold/dq layer + owner), a
    single-dependency test row (severity/column_name/inherited owner+layer),
    a warn-severity test, a multi-dependency `relationships` test
    (`model_refs` joins both sides), a test depending directly on a *source*
    (→ `bronze-source` layer), an unresolvable `unique_id` fallback,
    `load_asset_freshness` (pass row + runtime-error row), `build_run_summary`
    counts, `ManifestIndex.get()` node/source fallback.
  * `test_runner.py` — `parse_artifacts()` against the fixture set; missing
    `manifest.json`/`run_results.json` raise `FileNotFoundError`; missing
    `sources.json` is optional (empty freshness rows, no error).
  * `test_cli.py` — argparse defaults/overrides for `load --target-dir` and
    `-v`.
  * `tests/fixtures/{manifest,run_results,sources}.json` — small hand-built
    dbt artifact fixtures covering the shapes above.

## Real-manifest verification (beyond the crafted fixtures)

Ran `uv run dbt parse` inside `transform/dbt/` (no source files touched;
only regenerated `target/manifest.json` etc., which is expected/allowed —
Trino unreachable so `parse` is the only artifact-producing command that
works offline). Then, from a `uv run python` REPL inside `quality/`, called
`build_check_result`/`build_run_summary` directly against the **real**
27-model / 199-test manifest for a spread of node kinds (silver model,
gold model, dq model, single-dependency test, multi-dependency
`relationships` test) with synthetic status rows. All resolved correctly:
e.g. `stg_sis__districts` → `owner=data-platform, layer=silver`;
`dim_district` → `owner=education-analytics, layer=gold`; the
`relationships_stg_sis__enrollments_student_id...` test →
`model_refs='stg_sis__students,stg_sis__enrollments'`, `test_severity='ERROR'`
(confirmed the real project's `config.severity` casing is inconsistent —
`'ERROR'`/`'WARN'`/`'warn'` all appear across different test macros — the
loader stores it verbatim rather than normalizing, since the brief doesn't
require a canonical form).

## UNTESTED (live Trino load)

* `curl -s -m 3 localhost:8080/v1/info` → exit 7 (connection refused); Trino
  is not up in this environment.
* `transform/dbt/target/` has `manifest.json` (from `dbt parse`) but no
  `run_results.json` or `sources.json` — those are only written by `dbt
  build`/`dbt test`/`dbt source freshness`, none of which can run without a
  live Trino/Lakekeeper/MinIO stack.
* Consequently: `CREATE SCHEMA IF NOT EXISTS lakehouse.dq`, the three `CREATE
  TABLE IF NOT EXISTS` statements, and the delete-then-insert idempotent
  write path in `trino_loader.py` have **not** been exercised against a real
  Trino. They are correct by construction against the installed
  `trino==0.338.0` DBAPI client (`qmark` paramstyle confirmed via
  `trino.dbapi.paramstyle`; `Cursor.execute(sql, params)` /
  `Cursor.executemany(sql, seq_of_params)` signatures read directly from the
  installed package, not guessed) but should be exercised by the
  orchestrator's acceptance run via `just quality` (`cd quality && uv run
  edu-quality load`) once slice C's stack and a real `dbt build`/`dbt test`
  run have produced `run_results.json`.
* Actually ran `uv run edu-quality load` (default `--target-dir
  ../transform/dbt/target`) against the real project: it read
  `manifest.json` successfully and then raised
  `FileNotFoundError: run_results.json not found in
  ../transform/dbt/target` (exit 1) — the expected behavior given no build
  has run yet, not a loader bug.

## Commands run (final)

```
$ uv sync            # resolved fully from local uv cache, no network needed
Resolved 23 packages ...

$ uv run pytest -q
......................                                                   [100%]
22 passed in 0.25s

$ uv run ruff check .
All checks passed!

$ uv run edu-quality --help / edu-quality load --help
(both exit 0, usage printed)

$ uv run edu-quality load     # against real transform/dbt/target
FileNotFoundError: run_results.json not found in ../transform/dbt/target
(exit 1 — expected/documented UNTESTED path; Trino down, no dbt build has run)
```
