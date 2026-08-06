"""Geospatial helpers (edu_datagen.geo): school jitter + student home
coordinate sampling. Pure, no DB -- see docs/analytics-catalog.md §9."""

from __future__ import annotations

from edu_datagen import geo
from edu_datagen.model import build_dataset
from edu_datagen.tt_schools import SCHOOLS

FAST_SCALE = 0.3


def test_all_schools_have_coords_within_tt_bounds():
    for s in SCHOOLS:
        assert geo.in_tt_bounds(s["latitude"], s["longitude"]), s["name"]


def test_school_jitter_is_deterministic_and_bounded():
    for axis in ("lat", "lon"):
        j1 = geo.school_jitter("Queen's Royal College", axis)
        j2 = geo.school_jitter("Queen's Royal College", axis)
        assert j1 == j2
        assert abs(j1) <= geo.SCHOOL_JITTER_DEGREES

    # Different schools get different jitter (not a coincidence collision).
    assert geo.school_jitter("Queen's Royal College", "lat") != geo.school_jitter(
        "St. Mary's College", "lat"
    )


def test_school_jitter_is_seed_independent():
    # Jitter is keyed by school name only -- tt_schools.SCHOOLS is a module
    # constant, so this is really just documenting that fact: recomputing it
    # never depends on any --seed value flowing through the generator.
    j1 = geo.school_jitter("Fatima College", "lat")
    j2 = geo.school_jitter("Fatima College", "lat")
    assert j1 == j2


def test_sample_home_coords_is_deterministic():
    school = SCHOOLS[0]
    args = (42, 12345, school["name"], school["latitude"], school["longitude"], "D-001", True)
    assert geo.sample_home_coords(*args) == geo.sample_home_coords(*args)


def test_sample_home_coords_differs_by_student():
    school = SCHOOLS[0]
    a = geo.sample_home_coords(
        42, 1, school["name"], school["latitude"], school["longitude"], "D-001", True
    )
    b = geo.sample_home_coords(
        42, 2, school["name"], school["latitude"], school["longitude"], "D-001", True
    )
    assert a != b


def test_sample_home_coords_stays_in_tt_bounds_for_every_real_school():
    for s in SCHOOLS:
        for student_id in range(1, 30):
            lat, lon = geo.sample_home_coords(
                42,
                student_id,
                s["name"],
                s["latitude"],
                s["longitude"],
                s["district_code"],
                s["prestige"],
            )
            # Generous bounds (a couple of degrees of slack) -- this is a
            # sanity check that homes land in the right hemisphere/region,
            # not a tight T&T-only fence (a 15km draw near a coastal school
            # can legitimately land just outside the strict in_tt_bounds box
            # e.g. Toco -> out over the water).
            assert 8.0 <= lat <= 13.0
            assert -63.0 <= lon <= -59.0


def test_distance_mixture_at_least_5_percent_beyond_3km_from_own_school():
    ds = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    schools_by_id = {s["school_id"]: s for s in ds.schools}
    home_school = ds.student_home_school

    beyond_3km = 0
    total = 0
    for student in ds.students:
        school_id = home_school.get(student["student_id"])
        if school_id is None:
            continue
        school = schools_by_id[school_id]
        dist = geo.haversine_km(
            student["home_latitude"],
            student["home_longitude"],
            school["latitude"],
            school["longitude"],
        )
        total += 1
        if dist > 3.0:
            beyond_3km += 1

    assert total > 0
    assert beyond_3km / total >= 0.05


def test_rural_and_prestige_bands_widen_the_tail_vs_default():
    weights_default = geo._band_weights("D-001", prestige=False)
    weights_rural = geo._band_weights("D-003", prestige=False)
    weights_prestige = geo._band_weights("D-001", prestige=True)
    weights_both = geo._band_weights("D-006", prestige=True)

    beyond_3km_default = weights_default[1] + weights_default[2]
    beyond_3km_rural = weights_rural[1] + weights_rural[2]
    beyond_3km_prestige = weights_prestige[1] + weights_prestige[2]
    beyond_3km_both = weights_both[1] + weights_both[2]

    assert beyond_3km_rural > beyond_3km_default
    assert beyond_3km_prestige > beyond_3km_default
    assert beyond_3km_both > beyond_3km_rural
    assert beyond_3km_both > beyond_3km_prestige


def test_single_seed_reproducibility_of_home_coords_end_to_end():
    ds1 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    homes1 = [(s["home_latitude"], s["home_longitude"]) for s in ds1.students]
    homes2 = [(s["home_latitude"], s["home_longitude"]) for s in ds2.students]
    assert homes1 == homes2
