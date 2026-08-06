"""Pure, DB-free generation of the SIS operational dataset.

Every function here takes explicit inputs (seed, scale, dates) and returns
plain dict rows / dataclasses — no I/O, no wall-clock reads. This is what
`tests/test_determinism.py` exercises directly, and what `db.py` inserts
verbatim.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, date, datetime, timedelta

from edu_datagen.calendar_util import term_calendar
from edu_datagen.detrand import rng_for
from edu_datagen.gender_effects import gender_attendance_bump, gender_score_bump, gender_score_sigma
from edu_datagen.geo import sample_home_coords
from edu_datagen.idalloc import IdAllocator
from edu_datagen.namesdata import (
    AGE_AT_GRADE_START,
    FIRST_NAMES_F,
    FIRST_NAMES_M,
    FIRST_NAMES_X,
    GRADE_RANGES,
    LAST_NAMES,
    SECTION_LETTERS,
    SUBJECTS,
    grade_label,
)
from edu_datagen.profiles import (
    assign_school_profiles,
    build_school_ctx,
    school_time_effect,
    select_interventions,
)
from edu_datagen.tt_schools import DISTRICTS, SCHOOLS

# Fixed, non-wall-clock cutoff for the "in progress" second academic year:
# only terms 1-2 (of 3) are seeded; term 3 is left for `tick` to fill in.
# This keeps `seed` fully deterministic regardless of the real calendar date.
IN_PROGRESS_MAX_TERM = 2

SUBJECT_CODE = {
    "mathematics": "MATH",
    "english": "ENG",
    "science": "SCI",
    "social_studies": "SOSC",
}


@dataclass
class Dataset:
    districts: list[dict] = field(default_factory=list)
    schools: list[dict] = field(default_factory=list)
    school_district_map: list[dict] = field(default_factory=list)
    interventions: list[dict] = field(default_factory=list)
    students: list[dict] = field(default_factory=list)
    classes: list[dict] = field(default_factory=list)
    enrollments: list[dict] = field(default_factory=list)
    attendance_events: list[dict] = field(default_factory=list)
    assessments: list[dict] = field(default_factory=list)
    assessment_results: list[dict] = field(default_factory=list)
    dq_injected_defects: list[dict] = field(default_factory=list)

    # Not persisted; kept for tick/defect stages within the same run.
    ids: IdAllocator = field(default_factory=IdAllocator)
    student_home_school: dict[int, int] = field(default_factory=dict)

    def row_counts(self) -> dict[str, int]:
        return {
            "districts": len(self.districts),
            "schools": len(self.schools),
            "school_district_map": len(self.school_district_map),
            "interventions": len(self.interventions),
            "students": len(self.students),
            "classes": len(self.classes),
            "enrollments": len(self.enrollments),
            "attendance_events": len(self.attendance_events),
            "assessments": len(self.assessments),
            "assessment_results": len(self.assessment_results),
            "dq_injected_defects": len(self.dq_injected_defects),
        }


TABLE_ORDER = [
    "districts",
    "schools",
    "school_district_map",
    "interventions",
    "students",
    "classes",
    "enrollments",
    "attendance_events",
    "assessments",
    "assessment_results",
    "dq_injected_defects",
]


def _ts(d: date, hour: int = 8, minute: int = 0) -> datetime:
    return datetime(d.year, d.month, d.day, hour, minute, tzinfo=UTC)


def student_propensity(seed: int, student_id: int) -> float:
    """Per-student attendance propensity: chronic-absentee tail ~8%."""
    r = rng_for(seed, "propensity", student_id)
    if r.random() < 0.08:
        return r.uniform(0.60, 0.85)
    return r.uniform(0.92, 0.99)


def student_ability(seed: int, student_id: int) -> float:
    """Per-student assessment ability, 0-100 scale, before grade adjustment."""
    r = rng_for(seed, "ability", student_id)
    return max(5.0, min(99.0, r.gauss(65, 15)))


def gen_districts(seed: int, ids: IdAllocator) -> list[dict]:
    """The 8 real MoE districts (tt_schools.DISTRICTS) -- always generated in
    full regardless of `--scale`; they are cheap (8 rows) and every real
    school in tt_schools.SCHOOLS references one of these district_codes, so
    subsampling districts independently of schools would risk orphaning a
    sampled school. `--scale` instead subsamples SCHOOLS (see gen_schools)."""
    now = _ts(date(2020, 1, 1))
    out = []
    for d in DISTRICTS:
        out.append(
            {
                "district_id": ids.next("districts"),
                "district_code": d["code"],
                "district_name": d["name"],
                "region": d["region"],
                "created_at": now,
                "updated_at": now,
            }
        )
    return out


# Founding-era bounds used only to generate a plausible `opened_on`; real
# prestige schools skew older (many T&T "prestige" schools were founded in
# the colonial era), everything else is more recent.
_PRESTIGE_OPENED_YEAR_RANGE = (1850, 1960)
_OTHER_OPENED_YEAR_RANGE = (1960, 2015)


def gen_schools(seed: int, ids: IdAllocator, districts: list[dict], scale: float) -> list[dict]:
    """Builds `sis.schools` rows from the real T&T catalogue
    (tt_schools.SCHOOLS). At scale >= 1.0 every real school is included; at
    scale < 1.0 (small-scale tests) a deterministic seeded subset is used so
    tests stay fast without inventing any school.
    """
    district_id_by_code = {d["district_code"]: d["district_id"] for d in districts}
    rng = rng_for(seed, "schools")

    n_schools = min(len(SCHOOLS), max(1, round(len(SCHOOLS) * scale)))
    selected = list(SCHOOLS) if n_schools >= len(SCHOOLS) else rng.sample(SCHOOLS, k=n_schools)
    selected = sorted(selected, key=lambda s: s["code"])

    out = []
    for s in selected:
        prestige = bool(s["prestige"])
        year_lo, year_hi = _PRESTIGE_OPENED_YEAR_RANGE if prestige else _OTHER_OPENED_YEAR_RANGE
        school_rng = rng_for(seed, "schools", "detail", s["code"])
        opened_year = school_rng.randint(year_lo, year_hi)
        opened_on = date(opened_year, school_rng.randint(1, 12), school_rng.randint(1, 28))
        now = _ts(opened_on)
        out.append(
            {
                "school_id": ids.next("schools"),
                "school_code": s["code"],
                "school_name": s["name"],
                "district_id": district_id_by_code[s["district_code"]],
                "school_type": s["school_type"],
                "denomination": s["denomination"],
                # Real, town-level WGS84 coordinates (tt_schools.py) --
                # institutional fact, not part of the simulated population.
                "latitude": s["latitude"],
                "longitude": s["longitude"],
                "opened_on": opened_on,
                "created_at": now,
                "updated_at": now,
                # generator-only metadata, not DB columns:
                "_size_factor": school_rng.choices([1, 2, 3], weights=[0.5, 0.35, 0.15], k=1)[0],
                "_prestige": prestige,
                "_gender": s["gender"],
                "_district_code": s["district_code"],
            }
        )
    return out


def gen_school_district_map(schools: list[dict]) -> list[dict]:
    out = []
    for s in schools:
        out.append(
            {
                "school_id": s["school_id"],
                "district_id": s["district_id"],
                "valid_from": s["opened_on"],
            }
        )
    return out


def gen_classes(ids: IdAllocator, schools: list[dict], academic_year: str) -> list[dict]:
    """Sections per grade are driven by each school's `_size_factor`
    (school-size variation, set deterministically in gen_schools) — no
    additional randomness needed here."""
    now = _ts(date(int(academic_year), 1, 1))
    out = []
    for s in schools:
        grades = GRADE_RANGES[s["school_type"]]
        sections = s["_size_factor"]
        for grade in grades:
            for section_idx in range(sections):
                letter = SECTION_LETTERS[section_idx % len(SECTION_LETTERS)]
                out.append(
                    {
                        "class_id": ids.next("classes"),
                        "school_id": s["school_id"],
                        "academic_year": academic_year,
                        "grade_level": grade,
                        "class_name": f"{grade_label(s['school_type'], grade)}{letter}",
                        "created_at": now,
                        "updated_at": now,
                    }
                )
    return out


def _max_grade(school_type: str) -> int:
    return GRADE_RANGES[school_type].stop - 1


def gen_students_and_enrollments(
    seed: int,
    ids: IdAllocator,
    schools: list[dict],
    classes_by_year: dict[str, list[dict]],
    n_students: int,
    start_year: int,
) -> tuple[list[dict], list[dict]]:
    """Generate students plus their 2025 (start_year) and in-progress
    start_year+1 enrollments, advancing grade for continuing students.
    """
    rng = rng_for(seed, "students")
    year1 = str(start_year)
    year2 = str(start_year + 1)

    capacities = []
    for s in schools:
        grades = GRADE_RANGES[s["school_type"]]
        capacities.append(len(grades) * s["_size_factor"])
    school_ids = [s["school_id"] for s in schools]
    schools_by_id = {s["school_id"]: s for s in schools}

    classes_index: dict[tuple[int, str, int], list[dict]] = {}
    for year, class_list in classes_by_year.items():
        for c in class_list:
            key = (c["school_id"], year, c["grade_level"])
            classes_index.setdefault(key, []).append(c)

    students: list[dict] = []
    enrollments: list[dict] = []
    home_school: dict[int, int] = {}

    for _ in range(n_students):
        student_id = ids.next("students")
        school_id = rng.choices(school_ids, weights=capacities, k=1)[0]
        school = schools_by_id[school_id]
        home_school[student_id] = school_id

        grade = rng.randint(
            GRADE_RANGES[school["school_type"]].start, GRADE_RANGES[school["school_type"]].stop - 1
        )

        # Single-sex schools (real T&T boys'/girls' schools, see
        # tt_schools.py) must only enroll the matching gender; 'coed' schools
        # (government comprehensives, most primaries) get the general mix
        # with a tiny 'X' fraction.
        school_gender = school.get("_gender", "coed")
        if school_gender == "boys":
            gender = "M"
        elif school_gender == "girls":
            gender = "F"
        else:
            gender = rng.choices(["F", "M", "X"], weights=[0.48, 0.48, 0.04], k=1)[0]

        if gender == "F":
            first = rng.choice(FIRST_NAMES_F)
        elif gender == "M":
            first = rng.choice(FIRST_NAMES_M)
        else:
            first = rng.choice(FIRST_NAMES_X)
        last = rng.choice(LAST_NAMES)

        birth_year = start_year - AGE_AT_GRADE_START[grade]
        dob = date(birth_year, rng.randint(1, 12), rng.randint(1, 28))
        created = _ts(date(start_year, 1, 6))

        # Home coordinates (PII, see source-schema.sql): deterministic from
        # (seed, student_id), sampled around the ENROLLED school -- see
        # geo.sample_home_coords for the distance-mixture/bearing rules.
        home_lat, home_lon = sample_home_coords(
            seed,
            student_id,
            school["school_name"],
            school["latitude"],
            school["longitude"],
            school["_district_code"],
            school["_prestige"],
        )

        students.append(
            {
                "student_id": student_id,
                "student_code": f"STU-{student_id:06d}",
                "first_name": first,
                "last_name": last,
                "date_of_birth": dob,
                "gender": gender,
                "home_latitude": home_lat,
                "home_longitude": home_lon,
                "created_at": created,
                "updated_at": created,
            }
        )

        # --- Year 1 (start_year) enrollment ---
        candidates = classes_index.get((school_id, year1, grade), [])
        if not candidates:
            continue
        class1 = rng.choice(candidates)
        enrolled_on = date(start_year, 1, 6) + timedelta(days=rng.randint(0, 9))
        year1_outcome = rng.choices(
            ["active", "withdrawn", "transferred"], weights=[0.94, 0.03, 0.03], k=1
        )[0]
        withdrawn_on = None
        status1 = "active"
        if year1_outcome != "active":
            status1 = year1_outcome
            withdrawn_on = enrolled_on + timedelta(days=rng.randint(30, 300))
        enrollments.append(
            {
                "enrollment_id": ids.next("enrollments"),
                "student_id": student_id,
                "school_id": school_id,
                "class_id": class1["class_id"],
                "academic_year": year1,
                "enrolled_on": enrolled_on,
                "withdrawn_on": withdrawn_on,
                "status": status1,
                "created_at": created,
                "updated_at": created,
            }
        )

        # --- Year 2 (start_year+1, in progress): continuers only ---
        if status1 != "active":
            continue
        next_grade = grade + 1
        if next_grade > _max_grade(school["school_type"]):
            # Graduated: reflect on the year-1 record instead of a new row.
            enrollments[-1]["status"] = "graduated"
            enrollments[-1]["withdrawn_on"] = date(start_year, 11, 20)
            enrollments[-1]["updated_at"] = _ts(date(start_year, 11, 20))
            continue

        candidates2 = classes_index.get((school_id, year2, next_grade), [])
        if not candidates2:
            continue
        class2 = rng.choice(candidates2)
        enrolled_on2 = date(start_year + 1, 1, 6) + timedelta(days=rng.randint(0, 9))
        created2 = _ts(enrolled_on2)
        year2_outcome = rng.choices(
            ["active", "withdrawn", "transferred"], weights=[0.96, 0.02, 0.02], k=1
        )[0]
        withdrawn_on2 = None
        status2 = "active"
        if year2_outcome != "active":
            status2 = year2_outcome
            withdrawn_on2 = enrolled_on2 + timedelta(days=rng.randint(10, 100))
        enrollments.append(
            {
                "enrollment_id": ids.next("enrollments"),
                "student_id": student_id,
                "school_id": school_id,
                "class_id": class2["class_id"],
                "academic_year": year2,
                "enrolled_on": enrolled_on2,
                "withdrawn_on": withdrawn_on2,
                "status": status2,
                "created_at": created2,
                "updated_at": created2,
            }
        )

    return students, enrollments


_NEUTRAL_SCHOOL_CTX = {"school_id": None, "school_profile": "steady", "intervention": None}


def attendance_row_for_day(
    seed: int,
    ids: IdAllocator,
    student_id: int,
    enr: dict,
    academic_year: str,
    day: date,
    school_ctx: dict | None = None,
    gender: str | None = None,
) -> dict:
    """Deterministically compute one student's attendance row for one day.

    Keyed per-(student, academic_year, day) rather than consumed
    sequentially from a shared stream, so `tick` can extend attendance for
    new days independently of how much history already exists — re-running
    tick for a day already recorded reproduces the identical row (idempotent
    given the same allocated attendance_id).

    `school_ctx` (see profiles.build_school_ctx) carries the school's
    narrative profile + intervention state, which shifts this student's
    effective propensity for the day (seasonality + school x month noise +,
    for treated schools post-intervention, a gradual ramp). Defaults to a
    neutral ("steady", untreated) context when omitted, e.g. from call sites
    that don't (yet) track profiles.

    `gender` (docs/analytics-catalog.md overhaul brief, requirement 3) adds a
    small believable attendance edge for girls (see
    gender_effects.gender_attendance_bump); omitted/None => no effect, so
    existing callers that don't track gender are unaffected.
    """
    propensity = student_propensity(seed, student_id)
    att_effect, _ = school_time_effect(seed, school_ctx or _NEUTRAL_SCHOOL_CTX, day)
    g_effect = gender_attendance_bump(gender)
    effective_propensity = min(0.995, max(0.03, propensity + att_effect + g_effect))
    r = rng_for(seed, "attendance", academic_year, student_id, day.isoformat())
    present = r.random() < effective_propensity
    status = "P" if present else r.choices(["A", "L", "E"], weights=[0.6, 0.25, 0.15], k=1)[0]
    recorded_at = _ts(day, hour=8, minute=r.randint(0, 45))
    return {
        "attendance_id": ids.next("attendance_events"),
        "student_id": student_id,
        "class_id": enr["class_id"],
        "school_id": enr["school_id"],
        "attendance_date": day,
        "status": status,
        "recorded_at": recorded_at,
        "created_at": recorded_at,
        "updated_at": recorded_at,
    }


def gen_attendance(
    seed: int,
    ids: IdAllocator,
    enrollments: list[dict],
    academic_year: str,
    calendar: list[tuple[date, int]],
    school_ctx_by_id: dict[int, dict] | None = None,
    gender_by_student: dict[int, str] | None = None,
) -> list[dict]:
    school_ctx_by_id = school_ctx_by_id or {}
    gender_by_student = gender_by_student or {}
    out = []
    by_student: dict[int, dict] = {
        e["student_id"]: e for e in enrollments if e["academic_year"] == academic_year
    }
    for student_id, enr in by_student.items():
        window_end = enr["withdrawn_on"] or date(9999, 1, 1)
        school_ctx = school_ctx_by_id.get(enr["school_id"])
        gender = gender_by_student.get(student_id)
        for day, _term in calendar:
            if day < enr["enrolled_on"] or day > window_end:
                continue
            out.append(
                attendance_row_for_day(
                    seed, ids, student_id, enr, academic_year, day, school_ctx, gender
                )
            )
    return out


def gen_assessments(
    seed: int, ids: IdAllocator, academic_year: str, terms: tuple[int, ...] = (1, 2)
) -> list[dict]:
    now = _ts(date(int(academic_year), 4, 1))
    out = []
    for term in terms:
        for subject in SUBJECTS:
            code = f"{SUBJECT_CODE[subject]}-{academic_year}-T{term}"
            out.append(
                {
                    "assessment_id": ids.next("assessments"),
                    "assessment_code": code,
                    "assessment_name": f"{subject.capitalize()} Term {term} Assessment "
                    f"{academic_year}",
                    "subject": subject,
                    "academic_year": academic_year,
                    "term": term,
                    "max_score": 100.00,
                    "created_at": now,
                    "updated_at": now,
                }
            )
    return out


def gen_assessment_results(
    seed: int,
    ids: IdAllocator,
    assessments: list[dict],
    enrollments: list[dict],
    academic_year: str,
    school_ctx_by_id: dict[int, dict] | None = None,
    gender_by_student: dict[int, str] | None = None,
) -> list[dict]:
    school_ctx_by_id = school_ctx_by_id or {}
    gender_by_student = gender_by_student or {}
    enrolled = [e for e in enrollments if e["academic_year"] == academic_year]
    out = []
    for assessment in assessments:
        r = rng_for(seed, "results", assessment["assessment_code"])
        result_date = (
            date(int(academic_year), 4, 15)
            if assessment["term"] == 1
            else date(int(academic_year), 8, 15)
        )
        result_ts = _ts(result_date)
        for enr in enrolled:
            sat = r.random() < 0.85
            score = None
            if sat:
                gender = gender_by_student.get(enr["student_id"])
                ability = student_ability(seed, enr["student_id"])
                school_ctx = school_ctx_by_id.get(enr["school_id"], _NEUTRAL_SCHOOL_CTX)
                _, abl_effect = school_time_effect(seed, school_ctx, result_date)
                ability = max(0.0, min(100.0, ability + abl_effect))
                # Gender realism (docs/analytics-catalog.md requirement 3): a
                # small English-score edge for girls; boys draw from a wider
                # noise band (slightly higher variance). Single r.gauss()
                # call either way, so the shared rng stream stays in sync
                # across students regardless of gender.
                ability += gender_score_bump(assessment["subject"], gender)
                ability = max(0.0, min(100.0, ability))
                noise = r.gauss(0, gender_score_sigma(gender))
                pct = max(0.0, min(100.0, ability + noise))
                score = round(float(assessment["max_score"]) * pct / 100.0, 2)
            out.append(
                {
                    "result_id": ids.next("assessment_results"),
                    "assessment_id": assessment["assessment_id"],
                    "student_id": enr["student_id"],
                    "school_id": enr["school_id"],
                    "score": score,
                    "result_date": result_date,
                    "created_at": result_ts,
                    "updated_at": result_ts,
                }
            )
    return out


def scaled_count(base: int, scale: float, minimum: int = 1) -> int:
    return max(minimum, round(base * scale))


def build_dataset(seed: int, scale: float = 1.0, start_year: int = 2025) -> Dataset:
    """Generate the full baseline dataset (no defects yet — see defects.py).

    At scale=1.0: all 8 real T&T districts, all ~75 real T&T schools
    (tt_schools.py), and ~20k students (docs/analytics-catalog.md overhaul
    brief target: 15k-25k). `--scale` subsamples schools/students for fast
    small-scale test runs; districts are always generated in full (see
    gen_districts).
    """
    ids = IdAllocator()
    n_students = scaled_count(20_000, scale)

    districts = gen_districts(seed, ids)
    schools = gen_schools(seed, ids, districts, scale)
    school_district_map = gen_school_district_map(schools)

    # Believable-story layer (docs/plans/phase-next.md, Stream B): assign each
    # school a narrative archetype, then promote a deterministic subset of
    # 'struggling' schools to 'turnaround' (treated) with an intervention row,
    # leaving matched 'struggling' schools as untreated controls.
    assign_school_profiles(seed, schools)
    interventions = select_interventions(seed, ids, schools)
    school_ctx_by_id = build_school_ctx(schools, interventions)

    year1 = str(start_year)
    year2 = str(start_year + 1)
    classes_year1 = gen_classes(ids, schools, year1)
    classes_year2 = gen_classes(ids, schools, year2)
    classes = classes_year1 + classes_year2
    classes_by_year = {year1: classes_year1, year2: classes_year2}

    students, enrollments = gen_students_and_enrollments(
        seed, ids, schools, classes_by_year, n_students, start_year
    )
    gender_by_student = {s["student_id"]: s["gender"] for s in students}

    cal_year1 = term_calendar(start_year)
    cal_year2 = [(d, t) for (d, t) in term_calendar(start_year + 1) if t <= IN_PROGRESS_MAX_TERM]

    attendance = gen_attendance(
        seed, ids, enrollments, year1, cal_year1, school_ctx_by_id, gender_by_student
    )
    attendance += gen_attendance(
        seed, ids, enrollments, year2, cal_year2, school_ctx_by_id, gender_by_student
    )

    # Assessments happen ~2x/year (terms 1-2 only; see gen_assessments) plus
    # one further sitting (year2 term 1) so the intervention ramp has THREE
    # data points to show pre -> small early lift -> full lift, without
    # generating a year2 term-2 sitting past the in-progress attendance
    # cutoff (IN_PROGRESS_MAX_TERM).
    assessments_year1 = gen_assessments(seed, ids, year1, terms=(1, 2))
    assessments_year2 = gen_assessments(seed, ids, year2, terms=(1,))
    assessments = assessments_year1 + assessments_year2
    assessment_results = gen_assessment_results(
        seed, ids, assessments_year1, enrollments, year1, school_ctx_by_id, gender_by_student
    )
    assessment_results += gen_assessment_results(
        seed, ids, assessments_year2, enrollments, year2, school_ctx_by_id, gender_by_student
    )

    student_home_school = {
        e["student_id"]: e["school_id"] for e in enrollments if e["academic_year"] == year1
    }

    return Dataset(
        districts=districts,
        schools=schools,
        school_district_map=school_district_map,
        interventions=interventions,
        students=students,
        classes=classes,
        enrollments=enrollments,
        attendance_events=attendance,
        assessments=assessments,
        assessment_results=assessment_results,
        ids=ids,
        student_home_school=student_home_school,
    )
