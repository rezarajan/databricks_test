"""School profiles + interventions: the believable-story layer. Pure, no DB."""

from __future__ import annotations

from datetime import date, timedelta

from edu_datagen.idalloc import IdAllocator
from edu_datagen.profiles import (
    INTERVENTION_TYPES,
    INTERVENTION_WINDOW_END,
    INTERVENTION_WINDOW_START,
    NAMED_INTERVENTIONS,
    SCHOOL_PROFILES,
    assign_school_profiles,
    build_school_ctx,
    months_since_start,
    school_time_effect,
    select_interventions,
)


def _schools(n: int) -> list[dict]:
    return [{"school_id": i, "school_type": "combined"} for i in range(1, n + 1)]


def _schools_with_prestige(n_prestige: int, n_other: int) -> list[dict]:
    out = [
        {"school_id": i, "school_type": "secondary", "_prestige": True}
        for i in range(1, n_prestige + 1)
    ]
    out += [
        {"school_id": i, "school_type": "secondary", "_prestige": False}
        for i in range(n_prestige + 1, n_prestige + n_other + 1)
    ]
    return out


def test_assign_school_profiles_covers_every_school_with_a_valid_archetype():
    schools = _schools(12)
    assign_school_profiles(42, schools)
    assert len(schools) == 12
    for s in schools:
        assert s["school_profile"] in ("thriving", "steady", "struggling")


def test_assign_school_profiles_is_deterministic():
    schools1 = _schools(12)
    schools2 = _schools(12)
    assign_school_profiles(42, schools1)
    assign_school_profiles(42, schools2)
    assert [s["school_profile"] for s in schools1] == [s["school_profile"] for s in schools2]


def test_assign_school_profiles_handles_single_school():
    schools = _schools(1)
    assign_school_profiles(42, schools)
    assert schools[0]["school_profile"] in ("thriving", "steady", "struggling")


def test_assign_school_profiles_handles_empty_list():
    schools: list[dict] = []
    assign_school_profiles(42, schools)  # must not raise
    assert schools == []


def test_assign_school_profiles_prestige_schools_are_always_thriving():
    # T&T reference integrity: every real "prestige" school (see
    # tt_schools.py / docs/analytics-catalog.md) is thriving by hardcoded
    # fact, never by the weighted random draw applied to other schools.
    schools = _schools_with_prestige(n_prestige=8, n_other=20)
    assign_school_profiles(42, schools)
    prestige = [s for s in schools if s.get("_prestige")]
    others = [s for s in schools if not s.get("_prestige")]
    assert len(prestige) == 8
    assert all(s["school_profile"] == "thriving" for s in prestige)
    # Non-prestige schools are never forced to 'thriving'.
    assert all(s["school_profile"] in ("steady", "struggling") for s in others)
    # At least a believable mix exists among non-prestige schools.
    assert {s["school_profile"] for s in others} == {"steady", "struggling"}


def test_select_interventions_promotes_roughly_half_of_struggling_schools():
    schools = _schools(12)
    assign_school_profiles(42, schools)
    n_struggling_before = sum(1 for s in schools if s["school_profile"] == "struggling")
    ids = IdAllocator()
    interventions = select_interventions(42, ids, schools)

    n_turnaround = sum(1 for s in schools if s["school_profile"] == "turnaround")
    n_struggling_after = sum(1 for s in schools if s["school_profile"] == "struggling")
    treated_school_ids = {row["school_id"] for row in interventions}

    assert n_turnaround == len(treated_school_ids)
    if n_struggling_before >= 2:
        assert n_turnaround >= 1
        # At least one matched control remains untreated.
        assert n_struggling_after >= 1
        assert n_turnaround + n_struggling_after == n_struggling_before
    else:
        assert interventions == []


def test_select_interventions_needs_at_least_two_struggling_schools():
    # A single 'struggling' school can never get a matched control, so no
    # intervention is generated for it.
    schools = [
        {"school_id": 1, "school_profile": "struggling", "school_type": "secondary"},
        {"school_id": 2, "school_profile": "thriving", "school_type": "secondary"},
        {"school_id": 3, "school_profile": "steady", "school_type": "secondary"},
    ]
    ids = IdAllocator()
    interventions = select_interventions(42, ids, schools)
    assert interventions == []
    assert schools[0]["school_profile"] == "struggling"


def test_select_interventions_rows_have_valid_fields_within_window():
    schools = _schools(12)
    assign_school_profiles(42, schools)
    ids = IdAllocator()
    interventions = select_interventions(42, ids, schools)
    assert interventions  # scale=1.0-equivalent population always yields >= 1
    for row in interventions:
        assert row["intervention_name"] in NAMED_INTERVENTIONS
        assert row["intervention_type"] in INTERVENTION_TYPES
        assert (
            row["intervention_type"]
            == NAMED_INTERVENTIONS[row["intervention_name"]]["intervention_type"]
        )
        assert INTERVENTION_WINDOW_START <= row["start_date"] <= INTERVENTION_WINDOW_END
        assert row["description"]
        assert row["school_id"] in {s["school_id"] for s in schools}


def test_select_interventions_gives_1_or_2_named_rows_per_turnaround_school():
    schools = _schools(12)
    assign_school_profiles(42, schools)
    ids = IdAllocator()
    interventions = select_interventions(42, ids, schools)
    by_school: dict[int, list[dict]] = {}
    for row in interventions:
        by_school.setdefault(row["school_id"], []).append(row)
    turnaround_ids = {s["school_id"] for s in schools if s["school_profile"] == "turnaround"}
    assert set(by_school) == turnaround_ids
    for rows in by_school.values():
        assert 1 <= len(rows) <= 2
        # Only turnaround schools get named/described interventions.
        names = [r["intervention_name"] for r in rows]
        assert len(names) == len(set(names))  # no repeated programme per school


def test_select_interventions_stem_uplift_only_for_secondary_schools():
    schools = [
        {"school_id": i, "school_type": "primary", "school_profile": "struggling"}
        for i in range(1, 21)
    ]
    ids = IdAllocator()
    interventions = select_interventions(42, ids, schools)
    assert interventions  # primary-eligible struggling population promotes some
    assert all(row["intervention_name"] != "STEM Uplift" for row in interventions)


def test_select_interventions_literacy_boost_only_for_primary_schools():
    schools = [
        {"school_id": i, "school_type": "secondary", "school_profile": "struggling"}
        for i in range(1, 21)
    ]
    ids = IdAllocator()
    interventions = select_interventions(42, ids, schools)
    assert interventions
    assert all(row["intervention_name"] != "Literacy Boost T&T" for row in interventions)


def test_select_interventions_is_deterministic():
    schools1 = _schools(12)
    schools2 = _schools(12)
    assign_school_profiles(42, schools1)
    assign_school_profiles(42, schools2)
    interventions1 = select_interventions(42, IdAllocator(), schools1)
    interventions2 = select_interventions(42, IdAllocator(), schools2)
    assert interventions1 == interventions2


def test_build_school_ctx_maps_treated_and_control_schools():
    schools = [
        {"school_id": 1, "school_profile": "turnaround"},
        {"school_id": 2, "school_profile": "struggling"},
        {"school_id": 3, "school_profile": "thriving"},
    ]
    interventions = [
        {
            "school_id": 1,
            "intervention_type": "attendance",
            "start_date": date(2025, 6, 1),
        }
    ]
    ctx = build_school_ctx(schools, interventions)
    assert ctx[1]["intervention"] == {
        "start_date": date(2025, 6, 1),
        "intervention_type": "attendance",
    }
    assert ctx[2]["intervention"] is None
    assert ctx[3]["intervention"] is None
    assert ctx[1]["school_profile"] == "turnaround"


def test_months_since_start_signed_and_none_for_control():
    intervention = {"start_date": date(2025, 6, 15), "intervention_type": "x"}
    assert months_since_start(None, date(2025, 6, 15)) is None
    assert months_since_start(intervention, date(2025, 6, 15)) == 0
    assert months_since_start(intervention, date(2025, 5, 15)) == -1
    assert months_since_start(intervention, date(2026, 6, 15)) == 12


def test_school_time_effect_ramps_up_gradually_for_treated_school():
    school_ctx = {
        "school_id": 1,
        "school_profile": "turnaround",
        "intervention": {"start_date": date(2025, 6, 1), "intervention_type": "x"},
    }

    # Average over several noisy days per month to see the underlying trend
    # through the month-to-month noise.
    def avg_effect(day: date) -> float:
        samples = [
            school_time_effect(42, school_ctx, day + timedelta(days=d))[0] for d in range(0, 20, 3)
        ]
        return sum(samples) / len(samples)

    pre = avg_effect(date(2025, 5, 1))
    early_post = avg_effect(date(2025, 7, 1))
    late_post = avg_effect(date(2026, 4, 1))

    # Believable ramp: post-intervention effect grows over time, not a step.
    assert early_post > pre
    assert late_post > early_post


def test_school_time_effect_no_ramp_for_untreated_control_school():
    school_ctx = {"school_id": 2, "school_profile": "struggling", "intervention": None}

    def avg_effect(day: date) -> float:
        samples = [
            school_time_effect(42, school_ctx, day + timedelta(days=d))[0] for d in range(0, 20, 3)
        ]
        return sum(samples) / len(samples)

    early = avg_effect(date(2025, 7, 1))
    late = avg_effect(date(2026, 4, 1))
    # No systematic growth for an untreated school -- whatever drift exists
    # is bounded (seasonality + noise only), nowhere near a treated school's
    # ramp (see test_school_time_effect_ramps_up_gradually_for_treated_school).
    assert abs(late - early) < 0.05


def test_school_time_effect_deterministic():
    school_ctx = {
        "school_id": 7,
        "school_profile": "turnaround",
        "intervention": {"start_date": date(2025, 5, 15), "intervention_type": "x"},
    }
    day = date(2025, 11, 3)
    assert school_time_effect(42, school_ctx, day) == school_time_effect(42, school_ctx, day)


def test_school_time_effect_profile_ordering_thriving_beats_struggling():
    day = date(2025, 3, 15)  # before any intervention window
    thriving_ctx = {"school_id": 10, "school_profile": "thriving", "intervention": None}
    struggling_ctx = {"school_id": 11, "school_profile": "struggling", "intervention": None}

    def avg_effect(ctx: dict) -> float:
        samples = [school_time_effect(42, ctx, day + timedelta(days=7 * w))[0] for w in range(8)]
        return sum(samples) / len(samples)

    assert avg_effect(thriving_ctx) > avg_effect(struggling_ctx)


def test_school_profiles_constant_matches_documented_archetypes():
    assert set(SCHOOL_PROFILES) == {"thriving", "steady", "struggling", "turnaround"}


def test_named_interventions_catalog_matches_analytics_catalog():
    assert set(NAMED_INTERVENTIONS) == {
        "Literacy Boost T&T",
        "Attendance Matters",
        "School Feeding Plus",
        "STEM Uplift",
        "Guidance Plus",
    }
    assert set(INTERVENTION_TYPES) == {
        "literacy",
        "attendance",
        "nutrition",
        "curriculum",
        "social_emotional",
    }
    for info in NAMED_INTERVENTIONS.values():
        assert info["description"]
