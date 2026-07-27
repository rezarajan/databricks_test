# Slice J — End-to-end validation harness: report

## Summary

Built `scripts/` as a uv project (`edu-validate`, pinned `trino==0.338.0`,
`requests>=2.31`, `psycopg[binary]>=3.2,<4.0`) implementing
`scripts/validate.py`: 12 machine-checked acceptance checks per
`instructions.md` ("Acceptance test") / `docs/validation/agent-briefs/
J-validation.md`, each returning PASS/FAIL/SKIP with evidence (row counts,
ids, ranges, lineage paths) — no narrative judgments. `just validate` was
already correctly stubbed (`uv run --project scripts python
scripts/validate.py`); no change needed there. Audited every other data/infra
recipe against the real component CLIs (`--help`/`--version` on
`edu-datagen`, `edu-cdc`, `edu-quality`, `dbt`): **zero drift found**, all
recipes match exactly (see "Justfile audit" below).

Ran `uv run --project scripts python scripts/validate.py` (and `just
validate`) against the live kind cluster. `docs/validation/VALIDATION.md`
was written with the run below. `ruff check` on `scripts/validate.py` is
clean; the script `py_compile`s and runs with no unhandled exceptions.

## Actual output against current live state (2026-07-27)

```
#   CHECK                                    STATUS
---------------------------------------------------
1   platform services healthy                PASS
2   source seeded                            FAIL
3   CDC works                                FAIL
4   raw persisted (MinIO)                    FAIL
5   dbt built (silver + gold)                FAIL
6   quality checks surfaced defects          FAIL
7   catalogue populated (OpenMetadata)       SKIP
8   lineage exposed (OpenMetadata)           SKIP
9   governed metrics present                 FAIL
10  dashboards live (Superset)               FAIL
11  metric traceability (manifest lineage)   PASS
12  teardown/recreate documented             PASS

Summary: 3 PASS, 7 FAIL, 2 SKIP -> exit 1
```

This matches the expected current-state shape called out in the brief:
services-healthy PASSes, OM checks SKIP cleanly (no crash — `requests`
`ConnectionError` caught and converted to a clear SKIP reason), and every
data-lifecycle check FAILs with an actionable reason because slice K (seed →
ingest → dbt build → quality → catalog-sync → superset-init) has not run
yet:

* **2 source seeded** — FAIL: `sis.districts` doesn't exist yet (`just
  seed` not run). Verified live: `psql` to `localhost:5433/sis` connects
  fine (Postgres is up) but the `sis` schema is empty.
* **3 CDC works** — FAIL: guarded on check 2's state, fails fast at "source
  not seeded" without touching anything. Confirmed the guard is correctly
  ordered: it will only invoke `edu-datagen tick` + `edu-cdc stream --once`
  itself (to prove the *incremental* half of the check) once a bronze
  snapshot baseline already exists — so this run performed no mutations.
* **4 raw persisted** — FAIL: `bronze.attendance_events` doesn't exist
  (checked via Trino Iceberg `$files` metadata tables, no S3 credentials
  needed — this also proves the design works once data exists, since Trino
  is live).
* **5 dbt built** — FAIL: `transform/dbt/target/run_results.json` is absent
  (only `manifest.json`/`semantic_manifest.json` from slice E's `dbt
  parse` exist); `dbt --version` runs fine (1.9.10 / dbt-trino 1.9.3) so the
  toolchain itself is confirmed working.
* **6 quality checks surfaced** — FAIL: `lakehouse.dq.check_results`
  doesn't exist yet (depends on 5).
* **9 governed metrics present** — FAIL, but with useful partial credit:
  the manifest-static half (11 governed metrics parsed from
  `models/semantics/_metrics.yml`) is listed and correct; only the live
  half (`gold.mart_metrics_attendance_school` nonempty, `attendance_rate`
  in `[0,1]`) fails, because the mart doesn't exist yet.
* **10 dashboards live** — FAIL: confirmed live via the Superset API
  (logged in, `GET /api/v1/dashboard/` → 0 dashboards) that
  `superset-init` has not been run (H's bundle import is deferred to K).
* **11 metric traceability** — **PASS**, fully computable now (pure
  `manifest.json` `parent_map` walk, no live query needed):
  `mart_metrics_attendance_school -> mart_student_participation ->
  fct_attendance -> stg_sis__attendance_events -> bronze.attendance_events`
  (5 hops), landing on `source.education.bronze.attendance_events`, i.e.
  `sis.attendance_events`.
* **12 teardown/recreate documented** — PASS: `docs/runbook.md` §2
  documents both `just local-up` (recreate) and `just local-down`
  (teardown).
* **1 platform services healthy** — PASS: k8s Deployments
  minio/lakekeeper/trino/postgres-source/postgres-platform/redis/superset
  all 1/1 ready (`kubectl --context kind-edu-platform -n data-platform`);
  Trino `/v1/info`, MinIO `/minio/health/live`, Lakekeeper `/health`,
  Superset `/health` all HTTP 200. OpenMetadata (`openmetadata`/
  `opensearch` Deployments scaled to 0/0 in this run) is reported
  informationally and does **not** fail the check — confirmed no crash,
  clean SKIP-style note in the detail text.

Exit code is 1, correctly, since required (non-OM) checks are FAILing —
this is the accurate signal for the current pre-slice-K state, not a bug in
the harness.

## Justfile audit (drift check)

Verified every data-lifecycle recipe's command actually exists and matches
its component's real CLI, by running each with `--help`/`--version`:

| Recipe | Command | Verified against |
|---|---|---|
| `seed`/`tick` | `edu-datagen seed/tick` | `datagen/src/edu_datagen/cli.py` argparse subcommands — exact match |
| `ingest` | `edu-cdc snapshot && edu-cdc stream --once` | `ingestion/cdc/src/edu_cdc/cli.py` — exact match (`snapshot`, `stream --once`, `status`) |
| `dbt-build`/`test` | `dbt build`/`dbt test` | confirmed `uv run dbt --version` resolves (dbt-core 1.9.10, dbt-trino 1.9.3) inside `transform/dbt`'s existing `.venv`/`uv.lock` |
| `quality` | `edu-quality load` | `quality/src/edu_quality/cli.py` — exact match; default `--target-dir ../transform/dbt/target` resolves correctly from `quality/` cwd |
| `superset-init` | `uv run python import_assets.py` | `reporting/superset/import_assets.py` + its own `pyproject.toml`/`uv.lock` — exact match; live-tested login+`/api/v1/dashboard/` against the running Superset |
| `catalog-sync` | `./sync.sh` | `catalog/sync.sh` exists, executable, matches `catalog/recipes/*.yaml` |
| `validate` | `uv run --project scripts python scripts/validate.py` | already correctly stubbed; now backed by a real `scripts/pyproject.toml` |
| `bootstrap`/`local-up`/`local-down`/`endpoints` | shell scripts | all present, executable, unrelated to component CLI drift |
| `azure-*` | `tofu ...` / `./scripts/tofu-validate.sh` | out of scope for this slice; not touched |

**No drift found** — every recipe's command exists and its flags match the
real implementation. No justfile edits were needed.

One naming inconsistency noticed (not fixed, out of scope — not
`justfile` drift, a cross-component env-var naming mismatch): `datagen`
reads `SIS_PG_HOST/PORT/USER/PASSWORD/DATABASE`, while `catalog/sync.sh` and
`.env` use `SIS_DB_HOST/PORT/NAME/USER/PASSWORD`. Both happen to default to
the same values (`sis`/`sis_dev_password`/`5433`/`sis`) so nothing is
currently broken, but `.env`'s `SIS_DB_*` values are silently ignored by
`edu-datagen`. `scripts/validate.py` uses the `SIS_DB_*` convention (matching
`.env`/`catalog/sync.sh`) with the same defaults, so it stays correct either
way.

## UNTESTED

* **Checks 7/8 (OpenMetadata catalogue/lineage)** — cannot be live-verified
  in this environment since OM is crash-looping (owned by another agent).
  Confirmed they SKIP cleanly (no exception, clear reason) when OM is
  unreachable. The OM REST API shapes used (`/api/v1/tables?service=...`,
  `/api/v1/lineage/getLineage?fqn=...`) are written from the documented API
  and mirrored against `catalog/bootstrap.py`'s own FQN convention
  (`lakehouse.lakehouse.<schema>.<table>`), but the exact JSON response
  shape (esp. `upstreamEdges`/`downstreamEdges`/`columnsLineage` keys for
  check 8) is unverified against a live OM instance.
* **Check 3's incremental proof** (`tick` + `stream --once` sub-test) — code
  path only exercised as far as its guard clause (source not seeded); the
  actual tick/stream/re-verify sequence has not run against real data.
* **Check 10's per-dashboard chart-data verification** — only the "0
  dashboards" branch was exercised; the `/api/v1/dashboard/{id}/charts` +
  `/api/v1/chart/{id}/data/` walk is unverified against real imported
  dashboards.
* **Checks 5/6/9's live Trino table checks** — logic verified for the
  "table doesn't exist" branch only; the nonempty/row-count/range branches
  are unverified against real bronze/silver/gold/dq data (that's slice K).

None of the above caused a crash or an incorrect PASS in this run — every
untested branch is reachable code that a real slice-K run will exercise.

## Files touched

* `scripts/pyproject.toml` (new)
* `scripts/validate.py` (new, ~970 lines)
* `docs/validation/VALIDATION.md` (generated by running the harness)
* `docs/validation/agent-reports/J-validation.md` (this report)

`justfile` was read and audited but required no changes (already correctly
wired). `TASK_PROGRESS.md` was not edited, per instructions.
