"""Deterministic injection of the six DQ defect classes.

Every defect this module injects is logged to `sis.dq_injected_defects`
(defect_type, table_name, record_pk, note, injected_at) — the ground truth
the validation/quality slice compares its detectors against. Counts are
computed from fixed base values scaled by `--scale` (exact at scale=1.0, see
`docs/validation/agent-briefs/B-datagen.md`).
"""

from __future__ import annotations

from datetime import UTC, date, datetime, timedelta

from edu_datagen.detrand import rng_for
from edu_datagen.idalloc import IdAllocator
from edu_datagen.model import Dataset

# Base defect counts at scale=1.0, per the brief.
DEFECT_BASE_COUNTS: dict[str, int] = {
    "duplicate_student": 30,
    "duplicate_attendance": 50,
    "missing_identifier": 25,
    "invalid_attendance_status": 40,
    "orphaned_attendance": 35,
    "orphaned_assessment_result": 10,
    "district_mismatch_schools": 2,
}

LATE_ARRIVING_FRACTION = 0.02
ORPHAN_STUDENT_ID_BASE = 900_000
INVALID_STATUS_VALUES = ["X", "UNKNOWN", ""]


def scaled_defect_counts(scale: float) -> dict[str, int]:
    """Pure function: rounds each base count by scale. Exact at scale=1.0."""
    return {k: max(0, round(v * scale)) for k, v in DEFECT_BASE_COUNTS.items()}


def _log(
    ds: Dataset,
    ids: IdAllocator,
    defect_type: str,
    table_name: str,
    record_pk: int,
    note: str,
    injected_at: datetime,
) -> None:
    # sis.dq_injected_defects.record_pk is TEXT (per source-schema.sql) so it
    # can reference any table's surrogate PK, regardless of column type.
    ds.dq_injected_defects.append(
        {
            "defect_id": ids.next("dq_injected_defects"),
            "defect_type": defect_type,
            "table_name": table_name,
            "record_pk": str(record_pk),
            "note": note,
            "injected_at": injected_at,
        }
    )


def inject_duplicate_students(
    ds: Dataset, ids: IdAllocator, seed: int, n: int, injected_at: datetime
) -> int:
    eligible = [s for s in ds.students if s.get("student_code")]
    if not eligible or n <= 0:
        return 0
    rng = rng_for(seed, "defects", "duplicate_student")
    picks = rng.sample(eligible, k=min(n, len(eligible)))
    for orig in picks:
        new_id = ids.next("students")
        dup = dict(orig)
        dup["student_id"] = new_id
        dup["created_at"] = injected_at
        dup["updated_at"] = injected_at
        ds.students.append(dup)
        _log(
            ds,
            ids,
            "duplicate_record",
            "students",
            new_id,
            f"duplicate of student_id={orig['student_id']} "
            f"student_code={orig['student_code']}",
            injected_at,
        )
    return len(picks)


def inject_duplicate_attendance(
    ds: Dataset, ids: IdAllocator, seed: int, n: int, injected_at: datetime
) -> int:
    if not ds.attendance_events or n <= 0:
        return 0
    rng = rng_for(seed, "defects", "duplicate_attendance")
    picks = rng.sample(ds.attendance_events, k=min(n, len(ds.attendance_events)))
    for orig in picks:
        new_id = ids.next("attendance_events")
        dup = dict(orig)
        dup["attendance_id"] = new_id
        ds.attendance_events.append(dup)
        _log(
            ds,
            ids,
            "duplicate_record",
            "attendance_events",
            new_id,
            f"duplicate of attendance_id={orig['attendance_id']} "
            f"student_id={orig['student_id']} attendance_date={orig['attendance_date']}",
            injected_at,
        )
    return len(picks)


def inject_missing_identifier(
    ds: Dataset, ids: IdAllocator, seed: int, n: int, injected_at: datetime
) -> int:
    eligible = [s for s in ds.students if s.get("student_code")]
    if not eligible or n <= 0:
        return 0
    rng = rng_for(seed, "defects", "missing_identifier")
    picks = rng.sample(eligible, k=min(n, len(eligible)))
    for s in picks:
        old_code = s["student_code"]
        s["student_code"] = None
        s["updated_at"] = injected_at
        _log(
            ds,
            ids,
            "missing_identifier",
            "students",
            s["student_id"],
            f"student_code set to NULL (was {old_code})",
            injected_at,
        )
    return len(picks)


def inject_invalid_attendance_status(
    ds: Dataset, ids: IdAllocator, seed: int, n: int, injected_at: datetime
) -> int:
    if not ds.attendance_events or n <= 0:
        return 0
    rng = rng_for(seed, "defects", "invalid_attendance_status")
    picks = rng.sample(ds.attendance_events, k=min(n, len(ds.attendance_events)))
    for row in picks:
        old_status = row["status"]
        new_status = rng.choice(INVALID_STATUS_VALUES)
        row["status"] = new_status
        row["updated_at"] = injected_at
        _log(
            ds,
            ids,
            "invalid_attendance_status",
            "attendance_events",
            row["attendance_id"],
            f"status set to {new_status!r} (was {old_status})",
            injected_at,
        )
    return len(picks)


def inject_orphaned_fk(
    ds: Dataset,
    ids: IdAllocator,
    seed: int,
    n_attendance: int,
    n_results: int,
    injected_at: datetime,
    orphan_counter_start: int = ORPHAN_STUDENT_ID_BASE,
) -> int:
    rng = rng_for(seed, "defects", "orphaned_fk")
    orphan_id = orphan_counter_start
    total = 0

    if ds.attendance_events and n_attendance > 0:
        template_rows = rng.sample(
            ds.attendance_events, k=min(n_attendance, len(ds.attendance_events))
        )
        for template in template_rows:
            fake_student_id = orphan_id
            orphan_id += 1
            new_id = ids.next("attendance_events")
            row = dict(template)
            row["attendance_id"] = new_id
            row["student_id"] = fake_student_id
            row["created_at"] = injected_at
            row["updated_at"] = injected_at
            row["recorded_at"] = injected_at
            ds.attendance_events.append(row)
            _log(
                ds,
                ids,
                "orphaned_fk",
                "attendance_events",
                new_id,
                f"orphaned student_id={fake_student_id} (nonexistent)",
                injected_at,
            )
            total += 1

    if ds.assessment_results and n_results > 0:
        template_rows = rng.sample(
            ds.assessment_results, k=min(n_results, len(ds.assessment_results))
        )
        for template in template_rows:
            fake_student_id = orphan_id
            orphan_id += 1
            new_id = ids.next("assessment_results")
            row = dict(template)
            row["result_id"] = new_id
            row["student_id"] = fake_student_id
            row["created_at"] = injected_at
            row["updated_at"] = injected_at
            ds.assessment_results.append(row)
            _log(
                ds,
                ids,
                "orphaned_fk",
                "assessment_results",
                new_id,
                f"orphaned student_id={fake_student_id} (nonexistent)",
                injected_at,
            )
            total += 1

    return total


def inject_late_arriving(
    ds: Dataset, ids: IdAllocator, seed: int, fraction: float, injected_at: datetime
) -> int:
    if not ds.attendance_events or fraction <= 0:
        return 0
    rng = rng_for(seed, "defects", "late_arriving")
    n = max(1, round(len(ds.attendance_events) * fraction))
    picks = rng.sample(ds.attendance_events, k=min(n, len(ds.attendance_events)))
    for row in picks:
        delay_days = rng.randint(3, 30)
        old_recorded_at = row["recorded_at"]
        attendance_dt = datetime(
            row["attendance_date"].year,
            row["attendance_date"].month,
            row["attendance_date"].day,
            8,
            0,
            tzinfo=UTC,
        )
        row["recorded_at"] = attendance_dt + timedelta(
            days=delay_days, hours=rng.randint(0, 12)
        )
        row["updated_at"] = row["recorded_at"]
        _log(
            ds,
            ids,
            "late_arriving",
            "attendance_events",
            row["attendance_id"],
            f"recorded_at delayed {delay_days}d (was {old_recorded_at.isoformat()})",
            injected_at,
        )
    return len(picks)


def inject_district_mismatch(
    ds: Dataset, ids: IdAllocator, seed: int, n: int, injected_at: datetime
) -> int:
    if not ds.schools or not ds.districts or n <= 0:
        return 0
    rng = rng_for(seed, "defects", "district_mismatch")
    n = min(n, len(ds.schools))
    picks = rng.sample(ds.schools, k=n)
    district_ids = [d["district_id"] for d in ds.districts]
    map_by_school = {m["school_id"]: m for m in ds.school_district_map}
    for school in picks:
        current = school["district_id"]
        alt_choices = [d for d in district_ids if d != current] or district_ids
        new_district = rng.choice(alt_choices)
        m = map_by_school[school["school_id"]]
        m["district_id"] = new_district
        _log(
            ds,
            ids,
            "district_mismatch",
            "schools",
            school["school_id"],
            f"schools.district_id={current} vs school_district_map.district_id={new_district}",
            injected_at,
        )
    return len(picks)


def inject_all_defects(
    ds: Dataset, seed: int, scale: float, injected_at: datetime | None = None
) -> dict[str, int]:
    """Injects every defect class into `ds` in place. Returns actual counts
    achieved per defect_type (may be lower than requested if the dataset is
    too small at very low scale, e.g. scale << 1.0).
    """
    if injected_at is None:
        injected_at = datetime(date.today().year, 1, 1, tzinfo=UTC)
    counts = scaled_defect_counts(scale)
    ids = ds.ids

    achieved: dict[str, int] = {}
    achieved["duplicate_record_students"] = inject_duplicate_students(
        ds, ids, seed, counts["duplicate_student"], injected_at
    )
    achieved["duplicate_record_attendance"] = inject_duplicate_attendance(
        ds, ids, seed, counts["duplicate_attendance"], injected_at
    )
    achieved["missing_identifier"] = inject_missing_identifier(
        ds, ids, seed, counts["missing_identifier"], injected_at
    )
    achieved["invalid_attendance_status"] = inject_invalid_attendance_status(
        ds, ids, seed, counts["invalid_attendance_status"], injected_at
    )
    achieved["orphaned_fk"] = inject_orphaned_fk(
        ds,
        ids,
        seed,
        counts["orphaned_attendance"],
        counts["orphaned_assessment_result"],
        injected_at,
    )
    achieved["late_arriving"] = inject_late_arriving(
        ds, ids, seed, LATE_ARRIVING_FRACTION, injected_at
    )
    achieved["district_mismatch"] = inject_district_mismatch(
        ds, ids, seed, counts["district_mismatch_schools"], injected_at
    )
    return achieved
