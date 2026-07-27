"""Pure tick decision logic, no DB (per B-datagen.md: tick must be testable
against an in-memory state snapshot)."""

from __future__ import annotations

from datetime import UTC, date, datetime

from edu_datagen.idalloc import IdAllocator
from edu_datagen.tick import (
    build_new_attendance,
    days_to_add,
    maybe_duplicate_student,
    maybe_inject_tick_defects,
    maybe_missing_identifier,
    pick_student_updates,
)


def _calendar(n=10, year=2026, start_month=6, start_day=1):
    days = []
    d = date(year, start_month, start_day)
    while len(days) < n:
        if d.weekday() < 5:
            days.append((d, 1))
        d = date.fromordinal(d.toordinal() + 1)
    return days


def test_days_to_add_returns_only_days_after_last_recorded():
    cal = _calendar(10)
    last_recorded = cal[3][0]
    pending = days_to_add(cal, last_recorded, n_days=2)
    assert pending == cal[4:6]


def test_days_to_add_with_no_history_returns_from_start():
    cal = _calendar(10)
    pending = days_to_add(cal, None, n_days=3)
    assert pending == cal[:3]


def test_days_to_add_respects_n_days_cap():
    cal = _calendar(10)
    pending = days_to_add(cal, None, n_days=100)
    assert pending == cal


def test_build_new_attendance_respects_enrollment_window():
    ids = IdAllocator()
    enrollments = [
        {
            "student_id": 1,
            "school_id": 1,
            "class_id": 1,
            "enrolled_on": date(2026, 6, 1),
            "withdrawn_on": date(2026, 6, 3),
        },
        {
            "student_id": 2,
            "school_id": 1,
            "class_id": 1,
            "enrolled_on": date(2026, 6, 5),
            "withdrawn_on": None,
        },
    ]
    pending = [(date(2026, 6, 1), 1), (date(2026, 6, 3), 1), (date(2026, 6, 5), 1)]
    rows = build_new_attendance(42, ids, enrollments, "2026", pending)
    by_student = {}
    for r in rows:
        by_student.setdefault(r["student_id"], []).append(r["attendance_date"])
    assert by_student[1] == [date(2026, 6, 1), date(2026, 6, 3)]
    assert by_student[2] == [date(2026, 6, 5)]


def test_build_new_attendance_is_deterministic():
    ids1, ids2 = IdAllocator(), IdAllocator()
    enrollments = [
        {"student_id": 1, "school_id": 1, "class_id": 1,
         "enrolled_on": date(2026, 6, 1), "withdrawn_on": None}
    ]
    pending = [(date(2026, 6, 1), 1)]
    rows1 = build_new_attendance(42, ids1, enrollments, "2026", pending)
    rows2 = build_new_attendance(42, ids2, enrollments, "2026", pending)
    assert rows1 == rows2


def test_pick_student_updates_deterministic_given_anchor():
    candidates = [{"student_id": i} for i in range(1, 20)]
    anchor = date(2026, 6, 15)
    picks1 = pick_student_updates(42, candidates, anchor, datetime.now(UTC), n=3)
    picks2 = pick_student_updates(42, candidates, anchor, datetime.now(UTC), n=3)
    ids1 = [(p["student_id"], p["last_name"]) for p in picks1]
    ids2 = [(p["student_id"], p["last_name"]) for p in picks2]
    assert ids1 == ids2
    assert len(picks1) == 3


def test_maybe_inject_tick_defects_is_deterministic():
    ids = IdAllocator()
    ids.fast_forward("attendance_events", 1000)
    ids.fast_forward("dq_injected_defects", 1)
    new_attendance = [
        {
            "attendance_id": 1000 + i,
            "student_id": i,
            "class_id": 1,
            "school_id": 1,
            "attendance_date": date(2026, 6, 15),
            "status": "P",
            "recorded_at": datetime(2026, 6, 15, 8, tzinfo=UTC),
            "created_at": datetime(2026, 6, 15, 8, tzinfo=UTC),
            "updated_at": datetime(2026, 6, 15, 8, tzinfo=UTC),
        }
        for i in range(20)
    ]
    anchor = date(2026, 6, 15)
    injected_at = datetime(2026, 6, 16, tzinfo=UTC)

    ids_a = IdAllocator()
    ids_a.fast_forward("attendance_events", 1000)
    ids_a.fast_forward("dq_injected_defects", 1)
    rows_a, defects_a = maybe_inject_tick_defects(42, ids_a, new_attendance, anchor, injected_at)

    ids_b = IdAllocator()
    ids_b.fast_forward("attendance_events", 1000)
    ids_b.fast_forward("dq_injected_defects", 1)
    rows_b, defects_b = maybe_inject_tick_defects(42, ids_b, new_attendance, anchor, injected_at)

    assert rows_a == rows_b
    assert defects_a == defects_b


def test_maybe_missing_identifier_only_touches_null_code_when_gated():
    existing = [{"student_id": i, "student_code": f"STU-{i:06d}", "first_name": "A",
                 "last_name": "B", "created_at": None, "updated_at": None} for i in range(1, 30)]
    ids = IdAllocator()
    ids.fast_forward("dq_injected_defects", 1)
    anchor = date(2026, 6, 15)
    injected_at = datetime(2026, 6, 16, tzinfo=UTC)
    touched, defects = maybe_missing_identifier(42, ids, existing, anchor, injected_at)
    assert len(touched) == len(defects)
    for row in touched:
        assert row["student_code"] is None


def test_maybe_duplicate_student_creates_new_rows_only_when_gated():
    existing = [{"student_id": i, "student_code": f"STU-{i:06d}", "first_name": "A",
                 "last_name": "B", "created_at": None, "updated_at": None} for i in range(1, 30)]
    ids = IdAllocator()
    ids.fast_forward("students", 1000)
    ids.fast_forward("dq_injected_defects", 1)
    anchor = date(2026, 6, 15)
    injected_at = datetime(2026, 6, 16, tzinfo=UTC)
    new_rows, defects = maybe_duplicate_student(42, ids, existing, anchor, injected_at)
    assert len(new_rows) == len(defects)
    for row in new_rows:
        assert row["student_id"] >= 1000
