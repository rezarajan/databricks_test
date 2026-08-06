"""`tick`: advance the simulation by a small number of school days.

Split into pure decision functions (unit-testable without Postgres, taking
an in-memory snapshot of relevant DB state) and a thin DB-driving
orchestrator (`run_tick`) that loads state, calls the pure functions, and
writes results back. Re-running `run_tick` against the same DB state and
seed is deterministic: every "occasional" random decision is keyed off state
facts (the day being processed), never off wall-clock time or call count.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, date, datetime

from edu_datagen.calendar_util import term_calendar
from edu_datagen.defects import (
    inject_duplicate_attendance,
    inject_duplicate_students,
    inject_invalid_attendance_status,
    inject_late_arriving,
    inject_missing_identifier,
    inject_orphaned_fk,
)
from edu_datagen.detrand import rng_for
from edu_datagen.geo import sample_home_coords
from edu_datagen.idalloc import IdAllocator
from edu_datagen.model import Dataset, attendance_row_for_day
from edu_datagen.namesdata import (
    AGE_AT_GRADE_START,
    FIRST_NAMES_F,
    FIRST_NAMES_M,
    FIRST_NAMES_X,
    LAST_NAMES,
)
from edu_datagen.tt_schools import SCHOOL_BY_CODE

STUDENT_UPDATES_PER_TICK = 3
NEW_ENROLLMENTS_PER_TICK = 2
WITHDRAWALS_PER_TICK = 1


@dataclass
class TickResult:
    academic_year: str | None = None
    days_added: list[date] = field(default_factory=list)
    attendance_rows_inserted: int = 0
    new_defects: dict[str, int] = field(default_factory=dict)
    student_updates: int = 0
    new_enrollments: int = 0
    withdrawals: int = 0
    note: str = ""


def days_to_add(
    calendar: list[tuple[date, int]], last_recorded: date | None, n_days: int
) -> list[tuple[date, int]]:
    """Pure: which school days come next, given the last recorded date."""
    pending = [(d, t) for (d, t) in calendar if last_recorded is None or d > last_recorded]
    return pending[:n_days]


def build_new_attendance(
    seed: int,
    ids: IdAllocator,
    active_enrollments: list[dict],
    academic_year: str,
    pending: list[tuple[date, int]],
    school_ctx_by_id: dict[int, dict] | None = None,
    gender_by_student: dict[int, str] | None = None,
) -> list[dict]:
    """Pure: attendance rows for each active enrollment x each pending day.

    `school_ctx_by_id` (see db.school_context / profiles.build_school_ctx)
    continues the same believable story (profile bias + post-intervention
    ramp) for the days `tick` adds; defaults to a neutral context so
    existing callers/tests that don't track profiles are unaffected.

    `gender_by_student` (see db.gender_by_student) continues the gender
    attendance effect (edu_datagen.gender_effects); defaults to no effect so
    existing callers/tests that don't track gender are unaffected.
    """
    school_ctx_by_id = school_ctx_by_id or {}
    gender_by_student = gender_by_student or {}
    out = []
    for day, _term in pending:
        for enr in active_enrollments:
            if day < enr["enrolled_on"]:
                continue
            if enr.get("withdrawn_on") and day > enr["withdrawn_on"]:
                continue
            school_ctx = school_ctx_by_id.get(enr["school_id"])
            gender = gender_by_student.get(enr["student_id"])
            out.append(
                attendance_row_for_day(
                    seed, ids, enr["student_id"], enr, academic_year, day, school_ctx, gender
                )
            )
    return out


def maybe_inject_tick_defects(
    seed: int,
    ids: IdAllocator,
    new_attendance: list[dict],
    anchor: date,
    injected_at: datetime,
) -> tuple[list[dict], list[dict]]:
    """Pure: occasionally corrupt/duplicate/orphan a couple of the *new*
    attendance rows before insert (so these are plain INSERTs, never
    UPDATEs of history) and log them.

    Returns (final_attendance_rows, defect_log_rows).
    """
    ds = Dataset(ids=ids, attendance_events=[dict(r) for r in new_attendance])
    if not ds.attendance_events:
        return ds.attendance_events, ds.dq_injected_defects

    gate = rng_for(seed, "tick_gate", anchor.isoformat())
    if gate.random() < 0.5:
        inject_late_arriving(ds, ids, seed, fraction=0.1, injected_at=injected_at)
    if gate.random() < 0.3:
        inject_invalid_attendance_status(ds, ids, seed, n=1, injected_at=injected_at)
    if gate.random() < 0.2:
        inject_duplicate_attendance(ds, ids, seed, n=1, injected_at=injected_at)
    if gate.random() < 0.15:
        inject_orphaned_fk(ds, ids, seed, n_attendance=1, n_results=0, injected_at=injected_at)
    return ds.attendance_events, ds.dq_injected_defects


def maybe_missing_identifier(
    seed: int,
    ids: IdAllocator,
    existing_students: list[dict],
    anchor: date,
    injected_at: datetime,
) -> tuple[list[dict], list[dict]]:
    """Pure: occasionally NULL out one existing student's code. Returns
    (rows_needing_a_db_update, defect_log_rows)."""
    gate = rng_for(seed, "tick_gate_missing_identifier", anchor.isoformat())
    if gate.random() >= 0.2 or not existing_students:
        return [], []
    ds = Dataset(ids=ids, students=[dict(s) for s in existing_students])
    inject_missing_identifier(ds, ids, seed, n=1, injected_at=injected_at)
    touched = [s for s in ds.students if s["student_code"] is None]
    return touched, ds.dq_injected_defects


def maybe_duplicate_student(
    seed: int,
    ids: IdAllocator,
    existing_students: list[dict],
    anchor: date,
    injected_at: datetime,
) -> tuple[list[dict], list[dict]]:
    """Pure: occasionally duplicate one existing student. Returns
    (new_student_rows_to_insert, defect_log_rows)."""
    gate = rng_for(seed, "tick_gate_duplicate_student", anchor.isoformat())
    if gate.random() >= 0.2 or not existing_students:
        return [], []
    ds = Dataset(ids=ids, students=[dict(s) for s in existing_students])
    before = len(ds.students)
    inject_duplicate_students(ds, ids, seed, n=1, injected_at=injected_at)
    return ds.students[before:], ds.dq_injected_defects


def pick_student_updates(
    seed: int, candidates: list[dict], anchor: date, injected_at: datetime, n: int
) -> list[dict]:
    """Pure: a few name changes (not a DQ defect, just realistic churn)."""
    if not candidates:
        return []
    rng = rng_for(seed, "tick_student_update", anchor.isoformat())
    picks = rng.sample(candidates, k=min(n, len(candidates)))
    return [
        {
            "student_id": s["student_id"],
            "last_name": rng.choice(LAST_NAMES),
            "updated_at": injected_at,
        }
        for s in picks
    ]


def run_tick(conn, seed: int, days: int = 1) -> TickResult:
    """DB-driving orchestrator. Imports db lazily to keep this module
    importable (and its pure functions testable) without psycopg installed
    in constrained test environments."""
    from edu_datagen import db

    result = TickResult()

    year = db.latest_academic_year(conn)
    if year is None:
        result.note = "no enrollments found; run `edu-datagen seed` first"
        return result
    result.academic_year = year

    ids = IdAllocator()
    for table, max_id in db.max_ids(conn).items():
        ids.fast_forward(table, max_id + 1)

    calendar = term_calendar(int(year))
    last_date = db.last_attendance_date(conn, year)
    pending = days_to_add(calendar, last_date, days)

    injected_at = datetime.now(UTC)

    active_enr = db.active_enrollments(conn, year)
    school_ctx_by_id = db.school_context(conn)
    genders = db.gender_by_student(conn)
    new_attendance = build_new_attendance(
        seed, ids, active_enr, year, pending, school_ctx_by_id, genders
    )

    anchor = pending[-1][0] if pending else (last_date or date.today())

    final_attendance, attendance_defects = maybe_inject_tick_defects(
        seed, ids, new_attendance, anchor, injected_at
    )
    db.insert_rows(conn, "attendance_events", final_attendance)
    result.days_added = [d for d, _t in pending]
    result.attendance_rows_inserted = len(final_attendance)

    existing_students = db.sample_students(conn, limit=200)

    missing_id_updates, missing_id_defects = maybe_missing_identifier(
        seed, ids, existing_students, anchor, injected_at
    )
    if missing_id_updates:
        db.update_rows(conn, "students", "student_id", missing_id_updates)

    dup_student_rows, dup_student_defects = maybe_duplicate_student(
        seed, ids, existing_students, anchor, injected_at
    )
    if dup_student_rows:
        db.insert_rows(conn, "students", dup_student_rows)

    all_defects = attendance_defects + missing_id_defects + dup_student_defects
    db.insert_rows(conn, "dq_injected_defects", all_defects)

    result.new_defects = {}
    for d in all_defects:
        result.new_defects[d["defect_type"]] = result.new_defects.get(d["defect_type"], 0) + 1

    student_updates = pick_student_updates(
        seed, existing_students, anchor, injected_at, STUDENT_UPDATES_PER_TICK
    )
    if student_updates:
        db.update_rows(conn, "students", "student_id", student_updates)
    result.student_updates = len(student_updates)

    withdraw_rng = rng_for(seed, "tick_withdraw", anchor.isoformat())
    to_withdraw = withdraw_rng.sample(active_enr, k=min(WITHDRAWALS_PER_TICK, len(active_enr)))
    if to_withdraw:
        db.update_rows(
            conn,
            "enrollments",
            "enrollment_id",
            [
                {
                    "enrollment_id": e["enrollment_id"],
                    "status": "withdrawn",
                    "withdrawn_on": anchor,
                    "updated_at": injected_at,
                }
                for e in to_withdraw
            ],
        )
    result.withdrawals = len(to_withdraw)

    new_enroll_classes = db.sample_classes(conn, year, limit=20)
    new_enrollments_rows = []
    new_students_rows = []
    if new_enroll_classes:
        enr_rng = rng_for(seed, "tick_new_enrollment", anchor.isoformat())
        picks = enr_rng.sample(
            new_enroll_classes, k=min(NEW_ENROLLMENTS_PER_TICK, len(new_enroll_classes))
        )
        for cls in picks:
            new_student_id = ids.next("students")
            # Re-derived from school_code via tt_schools.SCHOOL_BY_CODE (see
            # tt_schools.py docstring): the single-sex constraint AND the
            # school's geo/story metadata for home-coordinate sampling below
            # are both datagen-only concepts, not persisted DB columns.
            school_ref = SCHOOL_BY_CODE.get(cls.get("school_code"), {})
            school_gender = school_ref.get("gender", "coed")
            if school_gender == "boys":
                gender = "M"
            elif school_gender == "girls":
                gender = "F"
            else:
                gender = enr_rng.choice(["F", "M", "X"])
            if gender == "F":
                first = enr_rng.choice(FIRST_NAMES_F)
            elif gender == "M":
                first = enr_rng.choice(FIRST_NAMES_M)
            else:
                first = enr_rng.choice(FIRST_NAMES_X)
            last = enr_rng.choice(LAST_NAMES)
            age = AGE_AT_GRADE_START.get(cls.get("grade_level"), 12)
            dob = date(int(year) - age, 6, 15)
            # Home coordinates (PII): same deterministic (seed, student_id)
            # sampling `seed` uses -- see geo.sample_home_coords.
            home_lat, home_lon = sample_home_coords(
                seed,
                new_student_id,
                school_ref.get("name", ""),
                school_ref.get("latitude", 0.0),
                school_ref.get("longitude", 0.0),
                school_ref.get("district_code", ""),
                bool(school_ref.get("prestige", False)),
            )
            new_students_rows.append(
                {
                    "student_id": new_student_id,
                    "student_code": f"STU-{new_student_id:06d}",
                    "first_name": first,
                    "last_name": last,
                    "date_of_birth": dob,
                    "gender": gender,
                    "home_latitude": home_lat,
                    "home_longitude": home_lon,
                    "created_at": injected_at,
                    "updated_at": injected_at,
                }
            )
            new_enrollments_rows.append(
                {
                    "enrollment_id": ids.next("enrollments"),
                    "student_id": new_student_id,
                    "school_id": cls["school_id"],
                    "class_id": cls["class_id"],
                    "academic_year": year,
                    "enrolled_on": anchor,
                    "withdrawn_on": None,
                    "status": "active",
                    "created_at": injected_at,
                    "updated_at": injected_at,
                }
            )
        if new_students_rows:
            db.insert_rows(conn, "students", new_students_rows)
            db.insert_rows(conn, "enrollments", new_enrollments_rows)
    result.new_enrollments = len(new_enrollments_rows)

    conn.commit()
    return result
