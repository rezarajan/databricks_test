# Slice D — CDC ingestion service: report

## Summary

Built `ingestion/cdc/` as a uv project (`edu_cdc` package, `edu-cdc` console
script, Python >=3.12). Implements `edu-cdc snapshot`, `edu-cdc stream`,
`edu-cdc status` per the brief and platform contracts. `uv run pytest` and
`uv run ruff check .` are clean; all `--help` invocations work. The
replication protocol (slot creation, wal2json message parsing, LSN handling,
Postgres schema introspection) was verified live against a throwaway
Postgres container. The Iceberg/Lakekeeper-side path (actual
snapshot/stream appends against the kind stack) is **UNTESTED** — the
`data-platform` namespace had no pods and `localhost:8181` refused
connections both at the start and end of this session (slice C had not yet
deployed the stack; `kubectl get pods -n data-platform` → "No resources
found", `curl -s localhost:8181` → connection refused / exit 7).

## Deliverables

* `ingestion/cdc/pyproject.toml` — pinned deps: `psycopg2-binary==2.9.9`,
  `pyiceberg[s3fs,pyarrow]==0.9.1`, `pyarrow==19.0.1` (pyiceberg 0.9.1
  requires `pyarrow<20,>=17`). Dev deps: pytest, ruff.
* `ingestion/cdc/src/edu_cdc/`:
  * `constants.py` — `TABLE_ALLOWLIST` / `TABLE_PRIMARY_KEYS`, derived from
    `platform/contracts/source-schema.sql`. **Contract discrepancy found**:
    the brief text says the allowlist is "the 9 sis.* tables ... including
    `school_district_map` and `dq_injected_defects`", but
    `source-schema.sql` has no `dq_injected_defects` table — it declares
    exactly 9 tables (districts, schools, school_district_map, students,
    classes, enrollments, attendance_events, assessments,
    assessment_results). I treated the DDL as authoritative (per
    `data-engineer.md`: "these contracts are binding") and built the
    allowlist from the actual 9 tables; `tests/test_allowlist.py` parses
    the DDL directly so this stays correct if the contract changes later.
    Flagging this for the orchestrator in case `dq_injected_defects` was
    meant to be added to the contract.
  * `config.py` — env-var settings, defaults matching platform-contract.md
    (and B-datagen.md's stated Postgres user/password:
    `sis`/`sis_dev_password`).
  * `typemap.py` — Postgres -> Iceberg type map (bigint/integer/text/date/
    timestamptz/boolean/numeric(p,s)) + wal2json column-type-string parsing.
  * `coerce.py` — wal2json value coercion (string dates/timestamps parsed;
    numeric handled whether it arrives as string *or* native JSON number —
    see "Live verification" below for why the latter matters).
  * `schema.py` — `information_schema` introspection +
    `build_iceberg_schema` (source columns optional/nullable, 4 envelope
    columns required, per cdc-envelope.md).
  * `wal2json.py` — pure wal2json (format-version 2) message parsing ->
    `ChangeEvent` -> `to_envelope_row`. Delete events (REPLICA IDENTITY
    DEFAULT) fill all non-key columns with NULL.
  * `lsn.py` — `pg_lsn` text <-> int conversion.
  * `catalog.py` — Lakekeeper REST catalog loader + `bronze` namespace
    helper.
  * `snapshot.py` — creates the `edu_cdc` wal2json slot before snapshotting
    (idempotent: reuses existing slot's `confirmed_flush_lsn` if present);
    server-side cursor bulk copy in 10k batches; skips tables with existing
    `_cdc_op='r'` rows unless `--force` (which drops+recreates the bronze
    table).
  * `stream.py` — manual `read_message()`/`select()` loop (not
    `consume_stream`, to get precise idle-timeout control for `--once`);
    buffers rows per table, flushes to Iceberg at a 1000-row threshold or on
    exit, sends replication feedback only after a flush commits
    (at-least-once).
  * `status.py` — per-table `_cdc_op` counts + max LSN via a full-column
    scan; slot lag = `pg_current_wal_lsn() - confirmed_flush_lsn` in bytes.
  * `cli.py` — argparse-based `edu-cdc` entry point.
* `ingestion/cdc/tests/` — 55 pytest cases, no external services:
  `test_typemap.py`, `test_coerce.py`, `test_wal2json.py` (fixtures under
  `tests/fixtures/`, including one **captured verbatim from the live
  wal2json test**), `test_lsn.py`, `test_schema.py`, `test_allowlist.py`
  (parses `source-schema.sql` directly, doesn't just import the constant).

## Live verification (replication protocol only, no Iceberg)

Per the orchestrator's fallback instructions, spun up a throwaway Postgres
via `docker run -d --name sis-cdc-test -p 5545:5432 debezium/postgres:16`
(env `sis`/`sis_dev_password`/`sis`). The stock `debezium/postgres:16` image
does **not** ship the `wal2json` plugin (only `decoderbufs`/`test_decoding`);
installed it via `apt-get install postgresql-16-wal2json` inside the running
container (network available, worked cleanly). Created `sis.students` and
`sis.assessment_results` tables matching source-schema.sql, then, pointing
`edu_cdc` at `localhost:5545` via env vars, ran real code (not mocks):

* `snapshot.connect_postgres` + `snapshot.ensure_replication_slot` —
  successfully created the `edu_cdc` slot with plugin `wal2json` and
  returned its `confirmed_flush_lsn` as an int.
* `schema.introspect_table_columns` + `schema.build_iceberg_schema` —
  produced the correct Iceberg schema (8 optional source fields + 4 required
  envelope fields) and `schema.as_arrow()` produced a matching pyarrow
  schema with field-id metadata.
* `stream.connect_replication` + `cur.start_replication(... wal2json,
  format-version 2 ...)` + a manual `read_message()` loop — consumed real
  INSERT/UPDATE/DELETE messages from live DML (insert student + assessment
  result, update student, delete student) and ran them through
  `wal2json.parse_wal2json_message` / `to_envelope_row`. Output matched
  expectations exactly: correct `_cdc_op` codes, correct LSNs
  (`msg.data_start`), delete row nulled out all non-key columns, and the
  update's new values were used.
* **Discrepancy found and fixed**: the brief states wal2json "emits
  dates/timestamps/numerics as strings", but the live stream showed
  `numeric(6,2)` values (`score: 88.5`) sent as an **unquoted JSON number**,
  not a string, while dates/timestamps were indeed quoted strings (e.g.
  `"2026-07-27 17:49:56.987973+00"`). `coerce.py` already routed numeric
  values through `str(value)` before `Decimal(...)`, so this worked
  correctly without changes, but I added a regression fixture
  (`insert_assessment_results_native_numeric.json`, captured verbatim from
  the live run) and test to lock in both representations.
* `cur.send_feedback(flush_lsn=..., reply=True)` — worked without error
  against the live server.

Container `sis-cdc-test` was removed after verification
(`docker rm -f sis-cdc-test`); confirmed absent from `docker ps -a`.

## UNTESTED (Iceberg/Lakekeeper-side)

Not executed — `data-platform` namespace / kind cluster (`edu-platform`)
were not up at any point during this session (checked at start and end):

* `edu-cdc snapshot` against a real Lakekeeper catalog + MinIO (namespace
  creation, table creation, `table.append`, idempotent skip/`--force`
  replace).
* `edu-cdc stream` end-to-end append to bronze Iceberg tables + replication
  feedback tied to a real Iceberg commit.
* `edu-cdc status` reading real bronze tables and real
  `pg_replication_slots` lag.

These are correct by construction against the documented pyiceberg 0.9.1
API (`Catalog.create_namespace_if_not_exists`, `create_table`,
`table_exists`, `load_table`, `Table.append`, `Table.scan`,
`Schema.as_arrow()` — all signatures/behavior confirmed via `uv run python`
introspection against the installed package, not guessed) but have not run
against a live Trino/Lakekeeper/MinIO stack. The orchestrator's full
acceptance run should exercise `just ingest` (`edu-cdc snapshot && edu-cdc
stream --once`) once slice C's stack is ready and datagen (slice B) has
seeded `sis.*`.

## Commands run (final)

```
$ uv run pytest -q
.......................................................                  [100%]
55 passed in 0.10s

$ uv run ruff check .
All checks passed!

$ uv run edu-cdc --help / snapshot --help / stream --help / status --help
(all exit 0, usage printed)
```
