"""T&T reference-data integrity (docs/analytics-catalog.md overhaul brief):
every real school maps to a real district, single-sex schools enroll the
correct gender, and prestige schools always land 'thriving'. Pure, no DB."""

from __future__ import annotations

from edu_datagen import geo
from edu_datagen.idalloc import IdAllocator
from edu_datagen.model import build_dataset, gen_districts, gen_schools
from edu_datagen.profiles import assign_school_profiles
from edu_datagen.tt_schools import DISTRICT_CODES, DISTRICTS, SCHOOL_BY_CODE, SCHOOLS


def test_all_8_real_moe_districts_present():
    assert len(DISTRICTS) == 8
    assert tuple(f"D-{i:03d}" for i in range(1, 9)) == DISTRICT_CODES
    assert {d["region"] for d in DISTRICTS} == {"Trinidad", "Tobago"}
    # Exactly one Tobago district (Tobago itself); the other 7 are Trinidad.
    assert sum(1 for d in DISTRICTS if d["region"] == "Tobago") == 1


def test_every_school_maps_to_a_real_district():
    for s in SCHOOLS:
        assert s["district_code"] in DISTRICT_CODES, s["name"]


def test_school_codes_are_unique_and_stable():
    codes = [s["code"] for s in SCHOOLS]
    assert len(codes) == len(set(codes))
    assert SCHOOL_BY_CODE["S-0001"]["name"] == SCHOOLS[0]["name"]


def test_schools_have_no_invented_names_only_declared_metadata():
    for s in SCHOOLS:
        assert s["school_type"] in ("primary", "secondary")
        assert s["gender"] in ("coed", "boys", "girls")
        assert isinstance(s["prestige"], bool)
        assert s["denomination"]


def test_generated_schools_carry_real_reference_data():
    ids = IdAllocator()
    districts = gen_districts(42, ids)
    schools = gen_schools(42, ids, districts, scale=1.0)
    assert len(schools) == len(SCHOOLS)
    names = {s["school_name"] for s in schools}
    assert names == {s["name"] for s in SCHOOLS}
    for s in schools:
        ref = SCHOOL_BY_CODE[s["school_code"]]
        assert s["denomination"] == ref["denomination"]
        assert s["school_type"] == ref["school_type"]


def test_prestige_schools_always_thriving_end_to_end():
    ids = IdAllocator()
    districts = gen_districts(42, ids)
    schools = gen_schools(42, ids, districts, scale=1.0)
    assign_school_profiles(42, schools)
    for s in schools:
        if s["_prestige"]:
            assert s["school_profile"] == "thriving", s["school_name"]


def test_single_sex_schools_enroll_only_the_correct_gender():
    # scale=0.3 keeps this fast while still sampling enough real schools
    # (including several single-sex ones, deterministically) to exercise the
    # constraint.
    ds = build_dataset(seed=42, scale=0.3, start_year=2025)
    schools_by_id = {s["school_id"]: s for s in ds.schools}
    students_by_id = {s["student_id"]: s for s in ds.students}

    checked_boys = checked_girls = 0
    for enr in ds.enrollments:
        school = schools_by_id[enr["school_id"]]
        ref = SCHOOL_BY_CODE[school["school_code"]]
        student = students_by_id[enr["student_id"]]
        if ref["gender"] == "boys":
            assert student["gender"] == "M", (school["school_name"], student)
            checked_boys += 1
        elif ref["gender"] == "girls":
            assert student["gender"] == "F", (school["school_name"], student)
            checked_girls += 1

    # Sanity: the sample actually included both kinds of single-sex school.
    assert checked_boys > 0
    assert checked_girls > 0


def test_every_school_has_in_bounds_tt_coordinates():
    for s in SCHOOLS:
        assert "latitude" in s and "longitude" in s, s["name"]
        assert geo.in_tt_bounds(s["latitude"], s["longitude"]), s["name"]


def test_every_school_lands_on_land():
    # Land-constraint revision: sample_home_coords rejection-samples against
    # geo.point_on_land, and the fallback path shrinks the draw toward the
    # school itself -- which only terminates correctly if every real school
    # (post-jitter) tests on-land under the coarse TT polygons. If a new
    # school fails this, widen the polygon locally (geo.TRINIDAD_POLYGON /
    # geo.TOBAGO_POLYGON) -- never move the school to fit the polygon.
    failures = [s["name"] for s in SCHOOLS if not geo.point_on_land(s["latitude"], s["longitude"])]
    assert failures == [], f"schools off-land under the coarse TT polygons: {failures}"


def test_no_two_schools_share_an_exact_coordinate():
    points = {(s["latitude"], s["longitude"]) for s in SCHOOLS}
    assert len(points) == len(SCHOOLS)


def test_generated_school_rows_carry_coordinates():
    ids = IdAllocator()
    districts = gen_districts(42, ids)
    schools = gen_schools(42, ids, districts, scale=1.0)
    for s in schools:
        ref = SCHOOL_BY_CODE[s["school_code"]]
        assert s["latitude"] == ref["latitude"]
        assert s["longitude"] == ref["longitude"]
        assert geo.in_tt_bounds(s["latitude"], s["longitude"])
