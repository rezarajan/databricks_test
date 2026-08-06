"""Defect-count bookkeeping: exact deterministic counts at scale=1.0, and
that every injected defect is logged with a resolvable record_pk. Pure
logic, no DB (per docs/validation/agent-briefs/B-datagen.md)."""

from __future__ import annotations

from datetime import UTC, datetime

import pytest

from edu_datagen.defects import inject_late_arriving, scaled_defect_counts
from edu_datagen.generate import generate_dataset
from edu_datagen.idalloc import IdAllocator
from edu_datagen.model import build_dataset


def test_scaled_defect_counts_exact_at_scale_one():
    counts = scaled_defect_counts(1.0)
    assert counts == {
        "duplicate_student": 30,
        "duplicate_attendance": 50,
        "missing_identifier": 25,
        "invalid_attendance_status": 40,
        "orphaned_attendance": 35,
        "orphaned_assessment_result": 10,
        "district_mismatch_schools": 2,
    }


def test_scaled_defect_counts_scale_half():
    counts = scaled_defect_counts(0.5)
    assert counts["duplicate_student"] == 15
    assert counts["missing_identifier"] == round(25 * 0.5)


# generate_dataset(scale=1.0) builds the real ~20k-student population (see
# docs/analytics-catalog.md overhaul brief); it's deterministic, so every
# test below that needs the real scale=1.0 defect counts shares ONE build
# via this module-scoped fixture rather than re-generating it per test.
@pytest.fixture(scope="module")
def scale_one_dataset():
    return generate_dataset(seed=42, scale=1.0, start_year=2025)


def test_generate_dataset_defect_totals_at_scale_one(scale_one_dataset):
    ds, achieved = scale_one_dataset

    by_type: dict[str, int] = {}
    for d in ds.dq_injected_defects:
        by_type[d["defect_type"]] = by_type.get(d["defect_type"], 0) + 1

    # duplicate_record covers both duplicated students (30) and duplicated
    # attendance (50) -> 80 total log rows of that defect_type.
    assert by_type["duplicate_record"] == 80
    assert by_type["missing_identifier"] == 25
    assert by_type["invalid_attendance_status"] == 40
    # orphaned_fk covers both attendance (35) and assessment_results (10).
    assert by_type["orphaned_fk"] == 45
    assert by_type["district_mismatch"] == 2
    assert by_type["late_arriving"] >= 1

    assert achieved["duplicate_record_students"] == 30
    assert achieved["duplicate_record_attendance"] == 50
    assert achieved["missing_identifier"] == 25
    assert achieved["invalid_attendance_status"] == 40
    assert achieved["orphaned_fk"] == 45
    assert achieved["district_mismatch"] == 2


def test_duplicate_students_are_real_new_rows_with_matching_natural_key(scale_one_dataset):
    ds, _ = scale_one_dataset
    students_by_id = {s["student_id"]: s for s in ds.students}

    dup_defects = [
        d
        for d in ds.dq_injected_defects
        if d["table_name"] == "students" and d["defect_type"] == "duplicate_record"
    ]
    assert len(dup_defects) == 30
    for d in dup_defects:
        new_row = students_by_id[int(d["record_pk"])]
        # exactly one other student shares this student_code (the original)
        siblings = [s for s in ds.students if s["student_code"] == new_row["student_code"]]
        assert len(siblings) >= 2


def test_missing_identifier_students_have_null_code(scale_one_dataset):
    ds, _ = scale_one_dataset
    missing_defects = [
        d for d in ds.dq_injected_defects if d["defect_type"] == "missing_identifier"
    ]
    students_by_id = {s["student_id"]: s for s in ds.students}
    assert len(missing_defects) == 25
    for d in missing_defects:
        assert students_by_id[int(d["record_pk"])]["student_code"] is None


def test_invalid_attendance_status_values(scale_one_dataset):
    ds, _ = scale_one_dataset
    attendance_by_id = {a["attendance_id"]: a for a in ds.attendance_events}
    invalid_defects = [
        d for d in ds.dq_injected_defects if d["defect_type"] == "invalid_attendance_status"
    ]
    assert len(invalid_defects) == 40
    for d in invalid_defects:
        assert attendance_by_id[int(d["record_pk"])]["status"] in ("X", "UNKNOWN", "")


def test_orphaned_fk_targets_nonexistent_students(scale_one_dataset):
    ds, _ = scale_one_dataset
    real_student_ids = {s["student_id"] for s in ds.students}
    attendance_by_id = {a["attendance_id"]: a for a in ds.attendance_events}
    results_by_id = {r["result_id"]: r for r in ds.assessment_results}

    orphan_defects = [d for d in ds.dq_injected_defects if d["defect_type"] == "orphaned_fk"]
    assert len(orphan_defects) == 45
    for d in orphan_defects:
        if d["table_name"] == "attendance_events":
            row = attendance_by_id[int(d["record_pk"])]
        else:
            row = results_by_id[int(d["record_pk"])]
        assert row["student_id"] >= 900_000
        assert row["student_id"] not in real_student_ids


def test_district_mismatch_disagrees_with_map(scale_one_dataset):
    ds, _ = scale_one_dataset
    mismatch_defects = [
        d for d in ds.dq_injected_defects if d["defect_type"] == "district_mismatch"
    ]
    assert len(mismatch_defects) == 2
    schools_by_id = {s["school_id"]: s for s in ds.schools}
    map_by_school = {m["school_id"]: m for m in ds.school_district_map}
    for d in mismatch_defects:
        school = schools_by_id[int(d["record_pk"])]
        mapped = map_by_school[int(d["record_pk"])]
        assert school["district_id"] != mapped["district_id"]


def test_late_arriving_is_roughly_two_percent():
    ds = build_dataset(seed=42, scale=0.05, start_year=2025)
    n_attendance_before_defects = len(ds.attendance_events)

    ids = IdAllocator()
    ids.fast_forward("attendance_events", n_attendance_before_defects + 1)
    ids.fast_forward("dq_injected_defects", 1)
    n = inject_late_arriving(
        ds, ids, seed=42, fraction=0.02, injected_at=datetime(2025, 12, 1, tzinfo=UTC)
    )
    assert n == round(n_attendance_before_defects * 0.02)
    assert all(d["defect_type"] == "late_arriving" for d in ds.dq_injected_defects)
