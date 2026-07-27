# Slice B — Seeded operational data generator

Persona: `.claude/agents/data-engineer.md` (read it and follow its standards).
Also read: `instructions.md` (Reference data domain), `platform/contracts/source-schema.sql`,
`platform/contracts/platform-contract.md`.

## Deliverables (under `datagen/`)

A uv project (python >=3.12, package `edu_datagen`, console script
`edu-datagen`) with pinned deps (psycopg[binary] or psycopg2-binary, faker
optional — determinism required, so prefer plain seeded `random` + small name
lists in code).

Commands:

1. `edu-datagen seed [--seed 42] [--scale 1.0] [--start-year 2025] [--drop]`
   - Connects to Postgres via env `SIS_PG_HOST/PORT/USER/PASSWORD/DATABASE`
     (defaults: localhost/5433/sis/sis_dev_password/sis per platform contract).
   - Creates schema by executing `platform/contracts/source-schema.sql`
     (read the file; do not duplicate DDL).
   - Generates, at scale 1.0: 3 districts (4 regions available), 12 schools,
     ~1,200 students, classes per school×grade, enrollments for academic years
     2025 and 2026 (2026 in progress), ~150 school days of attendance per year
     (weekdays, term calendar), 6 assessments (3 subjects × 2 terms) with
     results for ~85% of enrolled students.
   - Realistic distributions: per-student attendance propensity (most 92-99%
     present, a chronic-absentee tail ~8% of students at 60-85%), grade-level
     performance curves, school-size variation.
   - Injects EXACTLY these DQ defect classes, deterministic counts at scale 1,
     and records every injected defect in table `sis.dq_injected_defects`
     (defect_type, table_name, record_pk, note, injected_at) — this table is
     the ground truth the validation step compares against:
     * `duplicate_record`: ~30 duplicated students (same student_code, new
       surrogate id) and ~50 duplicated attendance events.
     * `missing_identifier`: ~25 students with NULL student_code.
     * `invalid_attendance_status`: ~40 attendance rows with status in
       ('X','UNKNOWN','').
     * `orphaned_fk`: ~35 attendance rows and ~10 assessment_results with
       student_id ≥ 900000 (nonexistent).
     * `late_arriving`: ~2% of attendance rows with recorded_at 3–30 days
       after attendance_date.
     * `district_mismatch`: 2 schools whose `schools.district_id` disagrees
       with `sis.school_district_map`.
2. `edu-datagen tick [--days 1]` — advances the simulation: yesterday's/today's
   attendance for active enrollments, a few late-arriving records for prior
   days, some student updates (name/contact changes), a couple of new
   enrollments/withdrawals, occasional new defects (same classes, logged).
   Re-runnable; deterministic given DB state + seed.
3. `edu-datagen summary` — prints row counts per table + defect counts.

Include pytest unit tests for determinism (same seed ⇒ same first N generated
entities) and defect-count bookkeeping (pure logic, no DB — factor generation
so it is testable without Postgres).

## Definition of done
`uv run pytest` passes; `uv run ruff check .` clean; `uv run edu-datagen --help`
works. DB-dependent paths: if no Postgres is reachable, mark UNTESTED. You MAY
start a throwaway docker Postgres 16 on port 5433
(`docker run -d --name sis-test -e POSTGRES_USER=sis -e POSTGRES_PASSWORD=sis_dev_password -e POSTGRES_DB=sis -p 5433:5432 postgres:16`)
to verify seed+summary end-to-end, and remove it afterwards. Report to
`docs/validation/agent-reports/B-datagen.md`. Do NOT edit TASK_PROGRESS.md.
