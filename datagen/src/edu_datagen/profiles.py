"""School narrative profiles + interventions: the "believable story" layer.

Every school gets a `school_profile` archetype (thriving/steady/struggling/
turnaround) that shapes its baseline attendance/assessment level and
month-to-month volatility. A deterministic subset of `struggling` schools
receive an intervention (`sis.interventions`) and are promoted to
`turnaround` (treated); the remaining `struggling` schools are untreated,
matched controls. From the intervention start date, treated schools ramp
toward a better baseline gradually (months, with month-to-month noise) --
never a step function -- see `school_time_effect`.

Pure, deterministic (detrand), DB-free: exercised directly by
`tests/test_profiles.py`, and consumed by `model.py` when generating
attendance/assessment rows.
"""

from __future__ import annotations

import math
from datetime import UTC, date, datetime, timedelta
from typing import TYPE_CHECKING

from edu_datagen.detrand import rng_for

if TYPE_CHECKING:
    from edu_datagen.idalloc import IdAllocator

SCHOOL_PROFILES = ("thriving", "steady", "struggling", "turnaround")

# Target population share for each STARTING archetype, applied only to
# non-prestige schools (see assign_school_profiles): every real "prestige"
# school (tt_schools.py, docs/analytics-catalog.md overhaul brief) is always
# 'thriving' by hardcoded fact, never by this weighted draw. 'turnaround' is
# never assigned directly here -- it is derived later by promoting a subset
# of 'struggling' schools (select_interventions).
PROFILE_WEIGHTS: dict[str, float] = {
    "thriving": 0.25,
    "steady": 0.40,
    "struggling": 0.35,
}

# Renormalized share of 'struggling' vs 'steady' among NON-prestige schools
# (thriving is excluded -- prestige is the only path to 'thriving').
_NON_PRESTIGE_WEIGHTS: dict[str, float] = {
    "struggling": PROFILE_WEIGHTS["struggling"],
    "steady": PROFILE_WEIGHTS["steady"],
}

# profile -> (attendance additive bias, month-to-month volatility [gauss sigma])
PROFILE_ATTENDANCE: dict[str, tuple[float, float]] = {
    "thriving": (0.05, 0.010),
    "steady": (0.0, 0.015),
    "struggling": (-0.12, 0.030),
    "turnaround": (-0.12, 0.030),  # identical to struggling until the ramp kicks in
}

# profile -> (assessment additive bias in points on a 0-100 scale, volatility)
PROFILE_ABILITY: dict[str, tuple[float, float]] = {
    "thriving": (8.0, 3.0),
    "steady": (0.0, 4.0),
    "struggling": (-10.0, 7.0),
    "turnaround": (-10.0, 7.0),
}

# Named, described intervention programmes (docs/analytics-catalog.md §5).
# `intervention_type` is a programme CATEGORY (not a free label): one of
# literacy | attendance | nutrition | curriculum | social_emotional, per
# platform/contracts/source-schema.sql. `school_types` restricts which
# school_type a programme is believable for (e.g. STEM Uplift's CSEC labs
# only make sense for a secondary school; Literacy Boost T&T targets Std
# 1-3, a primary-only grade band). Programmes not restricted by school_type
# apply to any (including synthetic test fixtures whose school_type isn't
# 'primary'/'secondary').
NAMED_INTERVENTIONS: dict[str, dict[str, object]] = {
    "Literacy Boost T&T": {
        "intervention_type": "literacy",
        "description": (
            "Reading-specialist coaching + levelled readers for Std 1–3; "
            "targets schools with SEA English scores in the bottom quartile."
        ),
        "school_types": {"primary"},
    },
    "Attendance Matters": {
        "intervention_type": "attendance",
        "description": (
            "SMS nudges to parents + attendance officers assigned; targets "
            "schools with chronic absenteeism > 20%."
        ),
        "school_types": None,
    },
    "School Feeding Plus": {
        "intervention_type": "nutrition",
        "description": (
            "Expanded School Nutrition Programme breakfast coverage; targets "
            "schools in low-income catchments."
        ),
        "school_types": None,
    },
    "STEM Uplift": {
        "intervention_type": "curriculum",
        "description": (
            "CSEC Math/Science lab refits + teacher PD; targets secondary "
            "schools with Math pass rates < 40%."
        ),
        "school_types": {"secondary"},
    },
    "Guidance Plus": {
        "intervention_type": "social_emotional",
        "description": (
            "Additional guidance officers + peer-mentoring; targets schools "
            "with high suspension/dropout indicators."
        ),
        "school_types": None,
    },
}

INTERVENTION_TYPES = tuple(sorted({v["intervention_type"] for v in NAMED_INTERVENTIONS.values()}))


def _eligible_programmes(school_type: str | None) -> list[str]:
    names = []
    for name, info in NAMED_INTERVENTIONS.items():
        allowed = info["school_types"]
        if allowed is None or school_type in allowed:
            names.append(name)
    return names


# Deterministic window treated schools start their intervention within.
# Narrow enough that the Term-2 (August) assessment sitting of the SAME
# academic year already shows a small, early lift for most treated schools,
# while the following year's Term-1 sitting shows a much larger one -- see
# docs/data-story-intervention-impact.md for the intended curve shape.
INTERVENTION_WINDOW_START = date(2025, 5, 1)
INTERVENTION_WINDOW_END = date(2025, 7, 15)

# Ramp shape: fraction of the max lift realized `months_since_start` after
# the intervention began (1 - exp(-t/tau)). tau=4.5 months means ~46% of the
# lift has materialized by month 4, ~78% by month 8, ~93% by month 12 --
# gradual, not a step.
RAMP_TAU_MONTHS = 4.5
MAX_ATTENDANCE_LIFT = 0.14
MAX_ABILITY_LIFT = 16.0
RAMP_NOISE_SIGMA = 0.18  # relative noise applied to the ramp fraction itself

# Mild, generic school-year seasonality (independent of profile/treatment):
# a trough in midwinter/midsummer, a bit higher right after each term start.
SEASONAL_ATTENDANCE_AMPLITUDE = 0.02
SEASONAL_ABILITY_AMPLITUDE = 3.0
SEASONAL_PHASE_DAYS = 30  # shifts the sine trough away from Jan 1


def _ts(d: date) -> datetime:
    return datetime(d.year, d.month, d.day, 9, 0, tzinfo=UTC)


def assign_school_profiles(seed: int, schools: list[dict]) -> None:
    """Assigns `school_profile` to every school IN PLACE, deterministically.

    Real "prestige" schools (`school["_prestige"] is True` -- see
    tt_schools.py) are always 'thriving': this is a hardcoded fact about
    those specific real schools, not a weighted draw. Every other school
    (including plain synthetic test fixtures with no `_prestige` key, which
    `.get(...)` treats as non-prestige) is split 'struggling'/'steady' using
    PROFILE_WEIGHTS's struggling:steady ratio, so the population-level shape
    (~25% thriving overall once prestige schools are counted in a full real
    run) still resembles the original weighted design.

    Counts are derived and rounded so they always sum to len(schools); any
    rounding remainder is handed to 'struggling' first, so small-scale runs
    (e.g. tests at scale << 1.0) still get at least one struggling school to
    try to pair for intervention/control.
    """
    n = len(schools)
    if n == 0:
        return

    prestige_schools = [s for s in schools if s.get("_prestige")]
    other_schools = [s for s in schools if not s.get("_prestige")]
    for s in prestige_schools:
        s["school_profile"] = "thriving"

    n_other = len(other_schools)
    if n_other == 0:
        return

    total_w = sum(_NON_PRESTIGE_WEIGHTS.values())
    counts = {k: int(n_other * (w / total_w)) for k, w in _NON_PRESTIGE_WEIGHTS.items()}
    remaining = n_other - sum(counts.values())
    cycle = ["struggling", "steady"]
    i = 0
    while remaining > 0:
        counts[cycle[i % len(cycle)]] += 1
        remaining -= 1
        i += 1

    labels = ["struggling"] * counts["struggling"] + ["steady"] * counts["steady"]
    # Rounding above is exact by construction; guard defensively anyway.
    while len(labels) < n_other:
        labels.append("struggling")
    labels = labels[:n_other]

    order = sorted(other_schools, key=lambda s: s["school_id"])
    rng = rng_for(seed, "school_profiles", "shuffle")
    rng.shuffle(order)
    for school, profile in zip(order, labels, strict=True):
        school["school_profile"] = profile


def select_interventions(seed: int, ids: IdAllocator, schools: list[dict]) -> list[dict]:
    """Promotes roughly half of the 'struggling' schools to 'turnaround'
    (mutating `school_profile` IN PLACE on those schools) and returns their
    `sis.interventions` rows. Requires >= 2 struggling schools so at least
    one stays an untreated control; otherwise returns no interventions
    (small-scale runs, e.g. `--scale` well below 1.0).
    """
    struggling = sorted(
        (s for s in schools if s["school_profile"] == "struggling"),
        key=lambda s: s["school_id"],
    )
    if len(struggling) < 2:
        return []

    rng = rng_for(seed, "interventions", "select")
    treated_n = max(1, len(struggling) // 2)
    ordered = list(struggling)
    rng.shuffle(ordered)
    treated_schools = ordered[:treated_n]

    window_days = (INTERVENTION_WINDOW_END - INTERVENTION_WINDOW_START).days
    rows = []
    for school in sorted(treated_schools, key=lambda s: s["school_id"]):
        school["school_profile"] = "turnaround"
        school_rng = rng_for(seed, "interventions", "detail", school["school_id"])

        eligible = _eligible_programmes(school.get("school_type"))
        # 1-2 named programmes per turnaround school (docs/analytics-catalog.md
        # requirement 2), skewed toward 1 so most schools show a single clear
        # programme while some show a combined push.
        n_programmes = 2 if (len(eligible) >= 2 and school_rng.random() < 0.35) else 1
        picks = school_rng.sample(eligible, k=min(n_programmes, len(eligible)))

        # Earliest start_date must be appended FIRST: build_school_ctx (below)
        # and db.school_context both resolve "the" driving intervention for
        # the post-intervention ramp as the earliest start_date per school
        # (db.school_context ORDERs BY start_date ASC before build_school_ctx
        # setdefault()s; here we replicate that by construction).
        offsets = sorted(school_rng.randint(0, max(window_days, 0)) for _ in range(len(picks)))
        for name, offset_days in zip(picks, offsets, strict=True):
            start_date = INTERVENTION_WINDOW_START + timedelta(days=offset_days)
            info = NAMED_INTERVENTIONS[name]
            created = _ts(start_date)
            rows.append(
                {
                    "intervention_id": ids.next("interventions"),
                    "school_id": school["school_id"],
                    "intervention_name": name,
                    "intervention_type": info["intervention_type"],
                    "start_date": start_date,
                    "description": info["description"],
                    "created_at": created,
                    "updated_at": created,
                }
            )
    return rows


def build_school_ctx(schools: list[dict], interventions: list[dict]) -> dict[int, dict]:
    """One entry per school: {"school_id", "school_profile", "intervention"}.
    `intervention` is None for control/non-turnaround schools, else
    {"start_date": date, "intervention_type": str}. Consumed by
    `school_time_effect`.
    """
    intervention_by_school: dict[int, dict] = {}
    for row in interventions:
        # A school never receives more than one intervention row in this
        # generator; `setdefault` is a defensive tie-break (earliest wins)
        # if that ever changes.
        intervention_by_school.setdefault(row["school_id"], row)

    ctx: dict[int, dict] = {}
    for s in schools:
        interv = intervention_by_school.get(s["school_id"])
        ctx[s["school_id"]] = {
            "school_id": s["school_id"],
            "school_profile": s["school_profile"],
            "intervention": (
                {
                    "start_date": interv["start_date"],
                    "intervention_type": interv["intervention_type"],
                }
                if interv is not None
                else None
            ),
        }
    return ctx


def _months_between(start: date, day: date) -> int:
    return (day.year - start.year) * 12 + (day.month - start.month)


def months_since_start(intervention: dict | None, day: date) -> int | None:
    """Signed month count from `intervention["start_date"]` to `day`; None
    for control/untreated schools."""
    if intervention is None:
        return None
    return _months_between(intervention["start_date"], day)


def school_time_effect(seed: int, school_ctx: dict, day: date) -> tuple[float, float]:
    """Returns (attendance_effect, ability_effect): additive deltas applied
    on top of each student's individual baseline propensity/ability for
    `day`. Combines: profile baseline bias, generic seasonality, a school x
    month noise term, and -- for treated schools only, from their
    intervention start -- a gradual post-intervention ramp with its own
    noise. Pure and deterministic given (seed, school_ctx, day).
    """
    profile = school_ctx.get("school_profile", "steady")
    school_id = school_ctx["school_id"]
    att_bias, att_vol = PROFILE_ATTENDANCE.get(profile, (0.0, 0.015))
    abl_bias, abl_vol = PROFILE_ABILITY.get(profile, (0.0, 4.0))

    day_of_year = day.timetuple().tm_yday
    angle = 2 * math.pi * (day_of_year - SEASONAL_PHASE_DAYS) / 365.0
    seasonal_att = SEASONAL_ATTENDANCE_AMPLITUDE * math.sin(angle)
    seasonal_abl = SEASONAL_ABILITY_AMPLITUDE * math.sin(angle)

    month_rng = rng_for(seed, "school_month_noise", school_id, day.year, day.month)
    att_noise = month_rng.gauss(0, att_vol)
    abl_noise = month_rng.gauss(0, abl_vol)

    att_ramp = 0.0
    abl_ramp = 0.0
    intervention = school_ctx.get("intervention")
    if intervention is not None and day >= intervention["start_date"]:
        months_since = _months_between(intervention["start_date"], day)
        if months_since >= 0:
            progress = 1 - math.exp(-months_since / RAMP_TAU_MONTHS)
            ramp_rng = rng_for(seed, "intervention_ramp_noise", school_id, day.year, day.month)
            ramp_noise = 1 + ramp_rng.gauss(0, RAMP_NOISE_SIGMA)
            att_ramp = MAX_ATTENDANCE_LIFT * progress * ramp_noise
            abl_ramp = MAX_ABILITY_LIFT * progress * ramp_noise

    att_effect = att_bias + seasonal_att + att_noise + att_ramp
    abl_effect = abl_bias + seasonal_abl + abl_noise + abl_ramp
    return att_effect, abl_effect
