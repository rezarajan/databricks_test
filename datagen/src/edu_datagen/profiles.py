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

# Target population share for each STARTING archetype. 'turnaround' is never
# assigned directly here -- it is derived later by promoting a subset of
# 'struggling' schools (select_interventions).
PROFILE_WEIGHTS: dict[str, float] = {
    "thriving": 0.25,
    "steady": 0.40,
    "struggling": 0.35,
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

INTERVENTION_TYPES = (
    "attendance_task_force",
    "tutoring_program",
    "leadership_change",
    "extended_learning_time",
)

INTERVENTION_DESCRIPTIONS: dict[str, str] = {
    "attendance_task_force": "Dedicated attendance officer plus family outreach program.",
    "tutoring_program": "Small-group after-school tutoring for core subjects.",
    "leadership_change": "New principal appointed with a district turnaround mandate.",
    "extended_learning_time": "Extended school day plus additional instructional blocks.",
}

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

    Counts are derived from PROFILE_WEIGHTS and rounded so they always sum to
    len(schools); any rounding remainder is handed to 'struggling' first, so
    small-scale runs (e.g. tests at scale << 1.0) still get at least one
    struggling school to try to pair for intervention/control.
    """
    n = len(schools)
    if n == 0:
        return
    counts = {k: int(n * w) for k, w in PROFILE_WEIGHTS.items()}
    remaining = n - sum(counts.values())
    cycle = ["struggling", "steady", "thriving"]
    i = 0
    while remaining > 0:
        counts[cycle[i % len(cycle)]] += 1
        remaining -= 1
        i += 1

    labels = (
        ["thriving"] * counts["thriving"]
        + ["steady"] * counts["steady"]
        + ["struggling"] * counts["struggling"]
    )
    # Rounding above is exact by construction; guard defensively anyway.
    while len(labels) < n:
        labels.append("struggling")
    labels = labels[:n]

    order = sorted(schools, key=lambda s: s["school_id"])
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
        offset_days = school_rng.randint(0, max(window_days, 0))
        start_date = INTERVENTION_WINDOW_START + timedelta(days=offset_days)
        intervention_type = school_rng.choice(INTERVENTION_TYPES)
        created = _ts(start_date)
        rows.append(
            {
                "intervention_id": ids.next("interventions"),
                "school_id": school["school_id"],
                "intervention_type": intervention_type,
                "start_date": start_date,
                "description": INTERVENTION_DESCRIPTIONS[intervention_type],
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
