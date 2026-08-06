"""Geospatial helpers: school coordinate jitter + deterministic student home
coordinates (docs/analytics-catalog.md §9 "Geospatial analytics").

Two independent deterministic layers:

1. School coordinates (`tt_schools.py`) are hardcoded town-level facts with a
   fixed, seed-INDEPENDENT jitter (keyed only by school name via a stable
   hash) so a given real school sits at the same point regardless of
   `--seed` -- it is an institutional fact, not part of the simulated
   population.
2. Student home coordinates are sampled around the student's enrolled school,
   deterministic from `(global seed, student_id)` via `edu_datagen.detrand`,
   so `tick` reproduces the same home for an existing student and assigns a
   home to a new student the same way `seed` does.

Distance mixture (student home vs. enrolled school), per the overhaul brief:

* Default: ~75% within 0.3-3.0 km, ~20% 3-8 km, ~5% 8-15 km.
* Rural districts (North Eastern, South Eastern, St. Patrick, Tobago): wider
  tail, ~60/28/12 -- these districts have sparser school networks, so pupils
  believably travel further.
* Prestige schools (island-wide catchments, e.g. traditional POS/San
  Fernando schools): also a wider tail even outside rural districts, ~40%
  beyond 3 km (60/28/12, same shape as rural for a simple, defensible
  story).
* Prestige school in a rural district (e.g. Shiva Boys' Hindu College,
  Bishop's High School): both effects compound -- an even wider tail.

Bearing (direction from the school) is uniform 0-360 degrees except for a
short list of geographically isolated coastal schools where an unrestricted
uniform draw could occasionally place a "far" home closer to a *different*
school than intended (undermining the "outside 3 km of ANY school" story for
exactly the rural tail that's supposed to demonstrate it). For those schools
the draw is restricted to an arc facing away from the nearest neighbouring
school/town -- see `_REMOTE_SCHOOL_BEARING_ARCS`.
"""

from __future__ import annotations

import hashlib
import math

from edu_datagen.detrand import rng_for

# --- Degrees <-> km ----------------------------------------------------

KM_PER_DEGREE_LAT = 110.57


def km_per_degree_lon(lat_deg: float) -> float:
    """Longitude degrees shrink toward the poles; at T&T's ~10-11N latitude
    this is roughly 108.7-108.9 km/degree."""
    return KM_PER_DEGREE_LAT * math.cos(math.radians(lat_deg))


def haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Great-circle distance in km. Used only by tests/verification SQL
    parity checks -- the generator itself uses the cheaper flat-earth
    degrees<->km approximation (accurate to well under 1% at T&T's scale and
    latitude), per the brief."""
    r = 6371.0088
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlambda / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


# --- T&T bounds (generous; real coords + jitter stay well inside) ------

TT_LAT_MIN, TT_LAT_MAX = 9.8, 11.5
TT_LON_MIN, TT_LON_MAX = -62.1, -60.3


def in_tt_bounds(lat: float, lon: float) -> bool:
    return TT_LAT_MIN <= lat <= TT_LAT_MAX and TT_LON_MIN <= lon <= TT_LON_MAX


# --- School coordinate jitter (seed-independent, stable per school) ----

SCHOOL_JITTER_DEGREES = 0.003


def school_jitter(school_name: str, axis: str) -> float:
    """Deterministic +/-SCHOOL_JITTER_DEGREES offset, keyed only by school
    name (never the runtime --seed) -- two different --seed values still
    place the same real school at the same point, matching the "institutional
    fact" framing in source-schema.sql."""
    digest = hashlib.sha256(f"tt_school_jitter::{school_name}::{axis}".encode()).hexdigest()
    frac = int(digest[:8], 16) / 0xFFFFFFFF  # uniform in [0, 1]
    return (frac * 2 - 1) * SCHOOL_JITTER_DEGREES


# --- Student home coordinate sampling -----------------------------------

# District codes with a sparser school network (see tt_schools.DISTRICTS):
# North Eastern, South Eastern, St. Patrick, Tobago.
RURAL_DISTRICT_CODES = frozenset({"D-003", "D-006", "D-007", "D-008"})

# (near_km_lo, near_km_hi, mid_km_lo, mid_km_hi, far_km_lo, far_km_hi)
_NEAR = (0.3, 3.0)
_MID = (3.0, 8.0)
_FAR = (8.0, 15.0)

# band weights: (near, mid, far) -- must sum to 1.0
DEFAULT_BAND_WEIGHTS = (0.75, 0.20, 0.05)
RURAL_BAND_WEIGHTS = (0.60, 0.28, 0.12)
PRESTIGE_BAND_WEIGHTS = (0.60, 0.28, 0.12)  # ~40% beyond 3 km, per the brief
PRESTIGE_RURAL_BAND_WEIGHTS = (0.50, 0.30, 0.20)  # both effects compound

# Isolated coastal schools (per the brief: "Toco/Matelot/Moruga/Cedros/
# Speyside scatter along the coastline directions, not toward other towns").
# Values are (center_bearing_degrees, half_width_degrees): the sampled
# bearing is restricted to this arc (0=N, 90=E, 180=S, 270=W) so the "far"
# tail actually lands away from the nearest neighbouring school/town rather
# than toward it. Chosen from the approximate real bearing to each school's
# nearest neighbour (computed once by hand from tt_schools.py's coordinates)
# -- not exact geography, just enough to keep the rural >3km-from-ANY-school
# story honest.
_REMOTE_SCHOOL_BEARING_ARCS: dict[str, tuple[float, float]] = {
    # Nearest towns (Sangre Grande, Valencia) are SW; scatter N/E/S along
    # the north-east coast instead.
    "Toco Secondary": (90.0, 120.0),
    "Toco RC Primary": (90.0, 120.0),
    # Nearest neighbours (Princes Town, Barrackpore, Rio Claro) cluster to
    # the north; scatter south, toward the south coast.
    "Moruga Secondary": (180.0, 90.0),
    # Nearest neighbours (Siparia/Fyzabad/Point Fortin) are NE; scatter
    # away, south/west along the peninsula and coast.
    "Cedros Secondary": (200.0, 130.0),
    # Nearest neighbour (Roxborough Anglican Primary) is SW (~6.5 km);
    # scatter N/E/S, away from it.
    "Speyside High School": (45.0, 110.0),
}


def _band_weights(district_code: str, prestige: bool) -> tuple[float, float, float]:
    rural = district_code in RURAL_DISTRICT_CODES
    if prestige and rural:
        return PRESTIGE_RURAL_BAND_WEIGHTS
    if prestige:
        return PRESTIGE_BAND_WEIGHTS
    if rural:
        return RURAL_BAND_WEIGHTS
    return DEFAULT_BAND_WEIGHTS


def sample_home_coords(
    seed: int,
    student_id: int,
    school_name: str,
    school_lat: float,
    school_lon: float,
    district_code: str,
    prestige: bool,
) -> tuple[float, float]:
    """Deterministic (seed, student_id) -> (home_latitude, home_longitude).

    Distance is drawn from a 3-band mixture (near/mid/far, see module
    docstring); direction is uniform 0-360 degrees except for a handful of
    isolated coastal schools (`_REMOTE_SCHOOL_BEARING_ARCS`), where it is
    restricted to an arc facing away from the nearest neighbouring school.
    """
    rng = rng_for(seed, "home_coords", student_id)

    weights = _band_weights(district_code, prestige)
    band = rng.choices([_NEAR, _MID, _FAR], weights=list(weights), k=1)[0]
    distance_km = rng.uniform(band[0], band[1])

    arc = _REMOTE_SCHOOL_BEARING_ARCS.get(school_name)
    if arc is not None:
        center, half_width = arc
        bearing = (center + rng.uniform(-half_width, half_width)) % 360.0
    else:
        bearing = rng.uniform(0.0, 360.0)

    bearing_rad = math.radians(bearing)
    dlat_km = distance_km * math.cos(bearing_rad)
    dlon_km = distance_km * math.sin(bearing_rad)

    home_lat = school_lat + dlat_km / KM_PER_DEGREE_LAT
    home_lon = school_lon + dlon_km / km_per_degree_lon(school_lat)
    return round(home_lat, 6), round(home_lon, 6)
