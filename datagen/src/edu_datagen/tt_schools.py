"""Real Trinidad & Tobago education reference data (docs/analytics-catalog.md).

Hardcoded, authoritative lists replacing the earlier synthetic
district/school generation: the 8 real Ministry of Education districts and
~75 real T&T schools (name, district, type, denomination/board, single-sex
constraint, "prestige" flag). This is the single source of truth `model.py`
builds `sis.districts` / `sis.schools` rows from.

`prestige=True` marks the traditional high-performing schools (see
`docs/analytics-catalog.md` / the overhaul brief) that `profiles.py` always
assigns `school_profile='thriving'`; every other school is a believable mix
of `steady`/`struggling` (a subset of the latter becomes `turnaround` via an
intervention -- see `profiles.py`).

`gender` is a datagen-only enrollment constraint (`'coed' | 'boys' |
'girls'`), not a persisted database column -- `tick.py` re-derives it from
`school_code` via `SCHOOL_BY_CODE` when enrolling new students so the
generator never emits an F student into a boys' school (or vice versa).

Deliberately NOT ~60 schools as the brief's rough estimate suggested: the
brief also says "use THIS authoritative list ... never invent fake ones",
and the list it hands us has 75 real schools. We kept every one of them
rather than dropping real schools to hit an approximate headcount -- see the
"contract deviations" note in docs/validation/datagen-tt-overhaul.md.

Coordinates: `latitude`/`longitude` on each raw tuple are the real,
approximate town-level WGS84 coordinates for that school (institutional
fact -- see `sis.schools.latitude/longitude` in
platform/contracts/source-schema.sql). `SCHOOLS` applies a small
deterministic +/-0.003 degree jitter (`geo.school_jitter`, keyed by school
name only, not the runtime `--seed`) so no two schools share an exact point.
"""

from __future__ import annotations

from edu_datagen.geo import school_jitter

DISTRICTS: list[dict[str, str]] = [
    {"code": "D-001", "name": "Port of Spain & Environs", "region": "Trinidad"},
    {"code": "D-002", "name": "St. George East", "region": "Trinidad"},
    {"code": "D-003", "name": "North Eastern", "region": "Trinidad"},
    {"code": "D-004", "name": "Caroni", "region": "Trinidad"},
    {"code": "D-005", "name": "Victoria", "region": "Trinidad"},
    {"code": "D-006", "name": "St. Patrick", "region": "Trinidad"},
    {"code": "D-007", "name": "South Eastern", "region": "Trinidad"},
    {"code": "D-008", "name": "Tobago", "region": "Tobago"},
]

DISTRICT_CODES: tuple[str, ...] = tuple(d["code"] for d in DISTRICTS)

# (name, district_code, school_type, denomination, gender, prestige, latitude, longitude)
# Coordinates: approximate, town-level WGS84 (docs/analytics-catalog.md §9).
_RAW_SCHOOLS: list[tuple[str, str, str, str, str, bool, float, float]] = [
    # --- D-001 Port of Spain & Environs ---------------------------------
    ("Queen's Royal College", "D-001", "secondary", "Government", "boys", True, 10.667, -61.520),
    ("St. Mary's College", "D-001", "secondary", "Catholic", "boys", True, 10.660, -61.512),
    ("Fatima College", "D-001", "secondary", "Catholic", "boys", True, 10.669, -61.535),
    (
        "St. Joseph's Convent (Port of Spain)",
        "D-001",
        "secondary",
        "Catholic",
        "girls",
        True,
        10.662,
        -61.512,
    ),
    ("Holy Name Convent", "D-001", "secondary", "Catholic", "girls", True, 10.667, -61.508),
    ("Bishop Anstey High School", "D-001", "secondary", "Anglican", "girls", True, 10.665, -61.506),
    ("Trinity College Moka", "D-001", "secondary", "Anglican", "boys", True, 10.700, -61.545),
    (
        "Diego Martin North Secondary",
        "D-001",
        "secondary",
        "Government",
        "coed",
        False,
        10.719,
        -61.566,
    ),
    ("St. James Secondary", "D-001", "secondary", "Government", "coed", False, 10.674, -61.532),
    (
        "Success Laventille Secondary",
        "D-001",
        "secondary",
        "Government",
        "coed",
        False,
        10.657,
        -61.485,
    ),
    (
        "Morvant Laventille Secondary",
        "D-001",
        "secondary",
        "Government",
        "coed",
        False,
        10.660,
        -61.470,
    ),
    (
        "Mucurapo East Secondary",
        "D-001",
        "secondary",
        "Government",
        "coed",
        False,
        10.667,
        -61.535,
    ),
    (
        "Tranquillity Government Primary",
        "D-001",
        "primary",
        "Government",
        "coed",
        False,
        10.660,
        -61.520,
    ),
    ("Newtown Boys' RC", "D-001", "primary", "Catholic", "boys", False, 10.663, -61.520),
    ("Sacred Heart Boys' RC", "D-001", "primary", "Catholic", "boys", False, 10.662, -61.515),
    ("Rosary Boys' RC", "D-001", "primary", "Catholic", "boys", False, 10.655, -61.505),
    ("Nelson Street Boys' RC", "D-001", "primary", "Catholic", "boys", False, 10.650, -61.505),
    # --- D-002 St. George East -------------------------------------------
    ("Hillview College", "D-002", "secondary", "Anglican", "boys", True, 10.648, -61.388),
    (
        "St. Augustine Girls' High School",
        "D-002",
        "secondary",
        "Presbyterian",
        "girls",
        True,
        10.641,
        -61.398,
    ),
    (
        "Lakshmi Girls' Hindu College",
        "D-002",
        "secondary",
        "Hindu",
        "girls",
        True,
        10.640,
        -61.400,
    ),
    (
        "San Juan North Secondary",
        "D-002",
        "secondary",
        "Government",
        "coed",
        False,
        10.655,
        -61.450,
    ),
    (
        "Barataria North Secondary",
        "D-002",
        "secondary",
        "Government",
        "coed",
        False,
        10.658,
        -61.462,
    ),
    ("St. George's College", "D-002", "secondary", "Government", "coed", False, 10.655, -61.462),
    ("Arima North Secondary", "D-002", "secondary", "Government", "coed", False, 10.645, -61.282),
    (
        "El Dorado East Secondary",
        "D-002",
        "secondary",
        "Government",
        "coed",
        False,
        10.643,
        -61.372,
    ),
    (
        "Curepe Presbyterian Primary",
        "D-002",
        "primary",
        "Presbyterian",
        "coed",
        False,
        10.640,
        -61.408,
    ),
    ("Tunapuna Hindu Primary", "D-002", "primary", "Hindu", "coed", False, 10.650, -61.389),
    (
        "St. Augustine South Government Primary",
        "D-002",
        "primary",
        "Government",
        "coed",
        False,
        10.635,
        -61.395,
    ),
    (
        "Arima Boys' Government Primary",
        "D-002",
        "primary",
        "Government",
        "boys",
        False,
        10.638,
        -61.283,
    ),
    # --- D-003 North Eastern ----------------------------------------------
    ("Sangre Grande Secondary", "D-003", "secondary", "Government", "coed", False, 10.587, -61.130),
    ("Toco Secondary", "D-003", "secondary", "Government", "coed", False, 10.835, -60.940),
    ("Valencia Secondary", "D-003", "secondary", "Government", "coed", False, 10.650, -61.203),
    (
        "Guaico Presbyterian Primary",
        "D-003",
        "primary",
        "Presbyterian",
        "coed",
        False,
        10.601,
        -61.155,
    ),
    ("Toco RC Primary", "D-003", "primary", "Catholic", "coed", False, 10.833, -60.945),
    (
        "Sangre Grande Government Primary",
        "D-003",
        "primary",
        "Government",
        "coed",
        False,
        10.589,
        -61.127,
    ),
    # --- D-004 Caroni --------------------------------------------------
    (
        "Presentation College Chaguanas",
        "D-004",
        "secondary",
        "Catholic",
        "boys",
        True,
        10.516,
        -61.411,
    ),
    ("Vishnu Boys' Hindu College", "D-004", "secondary", "Hindu", "boys", True, 10.530, -61.420),
    (
        "Chaguanas North Secondary",
        "D-004",
        "secondary",
        "Government",
        "coed",
        False,
        10.525,
        -61.405,
    ),
    (
        "Carapichaima East Secondary",
        "D-004",
        "secondary",
        "Government",
        "coed",
        False,
        10.455,
        -61.435,
    ),
    ("Couva East Secondary", "D-004", "secondary", "Government", "coed", False, 10.422, -61.445),
    ("Waterloo Secondary", "D-004", "secondary", "Government", "coed", False, 10.445, -61.470),
    (
        "Montrose Government Primary",
        "D-004",
        "primary",
        "Government",
        "coed",
        False,
        10.510,
        -61.400,
    ),
    (
        "Chaguanas Government Primary",
        "D-004",
        "primary",
        "Government",
        "coed",
        False,
        10.515,
        -61.410,
    ),
    ("Felicity Hindu Primary", "D-004", "primary", "Hindu", "coed", False, 10.505, -61.435),
    (
        "Exchange Presbyterian Primary",
        "D-004",
        "primary",
        "Presbyterian",
        "coed",
        False,
        10.425,
        -61.440,
    ),
    # --- D-005 Victoria --------------------------------------------------
    ("Naparima College", "D-005", "secondary", "Presbyterian", "boys", True, 10.280, -61.462),
    (
        "Naparima Girls' High School",
        "D-005",
        "secondary",
        "Presbyterian",
        "girls",
        True,
        10.279,
        -61.458,
    ),
    (
        "Presentation College San Fernando",
        "D-005",
        "secondary",
        "Catholic",
        "boys",
        True,
        10.283,
        -61.465,
    ),
    (
        "St. Joseph's Convent San Fernando",
        "D-005",
        "secondary",
        "Catholic",
        "girls",
        True,
        10.282,
        -61.460,
    ),
    (
        "ASJA Boys' College San Fernando",
        "D-005",
        "secondary",
        "Muslim",
        "boys",
        True,
        10.287,
        -61.455,
    ),
    (
        "ASJA Girls' College San Fernando",
        "D-005",
        "secondary",
        "Muslim",
        "girls",
        True,
        10.286,
        -61.452,
    ),
    (
        "Princes Town West Secondary",
        "D-005",
        "secondary",
        "Government",
        "coed",
        False,
        10.272,
        -61.375,
    ),
    (
        "Barrackpore East Secondary",
        "D-005",
        "secondary",
        "Government",
        "coed",
        False,
        10.222,
        -61.410,
    ),
    (
        "Grant Memorial Presbyterian Primary",
        "D-005",
        "primary",
        "Presbyterian",
        "coed",
        False,
        10.283,
        -61.463,
    ),
    (
        "San Fernando Boys' Government Primary",
        "D-005",
        "primary",
        "Government",
        "boys",
        False,
        10.280,
        -61.465,
    ),
    (
        "Marabella Government Primary",
        "D-005",
        "primary",
        "Government",
        "coed",
        False,
        10.305,
        -61.455,
    ),
    # --- D-006 St. Patrick -------------------------------------------------
    ("Shiva Boys' Hindu College", "D-006", "secondary", "Hindu", "boys", True, 10.180, -61.465),
    ("Siparia West Secondary", "D-006", "secondary", "Government", "coed", False, 10.145, -61.507),
    ("Fyzabad Secondary", "D-006", "secondary", "Government", "coed", False, 10.178, -61.545),
    (
        "Point Fortin East Secondary",
        "D-006",
        "secondary",
        "Government",
        "coed",
        False,
        10.180,
        -61.670,
    ),
    ("Cedros Secondary", "D-006", "secondary", "Government", "coed", False, 10.085, -61.855),
    ("Point Fortin RC Primary", "D-006", "primary", "Catholic", "coed", False, 10.176, -61.678),
    (
        "Siparia Union Presbyterian Primary",
        "D-006",
        "primary",
        "Presbyterian",
        "coed",
        False,
        10.145,
        -61.510,
    ),
    # --- D-007 South Eastern -----------------------------------------------
    (
        "Rio Claro West Secondary",
        "D-007",
        "secondary",
        "Government",
        "coed",
        False,
        10.305,
        -61.175,
    ),
    ("Mayaro Secondary", "D-007", "secondary", "Government", "coed", False, 10.290, -61.010),
    ("Moruga Secondary", "D-007", "secondary", "Government", "coed", False, 10.135, -61.270),
    (
        "Mayaro Government Primary",
        "D-007",
        "primary",
        "Government",
        "coed",
        False,
        10.288,
        -61.008,
    ),
    ("Rio Claro Hindu Primary", "D-007", "primary", "Hindu", "coed", False, 10.307, -61.178),
    # --- D-008 Tobago --------------------------------------------------
    ("Bishop's High School", "D-008", "secondary", "Anglican", "coed", True, 11.183, -60.735),
    ("Scarborough Secondary", "D-008", "secondary", "Government", "coed", False, 11.185, -60.740),
    ("Signal Hill Secondary", "D-008", "secondary", "Government", "coed", False, 11.170, -60.770),
    ("Speyside High School", "D-008", "secondary", "Government", "coed", False, 11.297, -60.538),
    (
        "Scarborough Methodist Primary",
        "D-008",
        "primary",
        "Methodist",
        "coed",
        False,
        11.182,
        -60.737,
    ),
    ("Moriah Government Primary", "D-008", "primary", "Government", "coed", False, 11.235, -60.685),
    (
        "Roxborough Anglican Primary",
        "D-008",
        "primary",
        "Anglican",
        "coed",
        False,
        11.253,
        -60.578,
    ),
]

SCHOOLS: list[dict[str, object]] = [
    {
        "code": f"S-{i:04d}",
        "name": name,
        "district_code": district_code,
        "school_type": school_type,
        "denomination": denomination,
        "gender": gender,
        "prestige": prestige,
        "latitude": round(lat + school_jitter(name, "lat"), 6),
        "longitude": round(lon + school_jitter(name, "lon"), 6),
    }
    for i, (
        name,
        district_code,
        school_type,
        denomination,
        gender,
        prestige,
        lat,
        lon,
    ) in enumerate(_RAW_SCHOOLS, start=1)
]

SCHOOL_BY_CODE: dict[str, dict[str, object]] = {s["code"]: s for s in SCHOOLS}

assert len(SCHOOLS) == len(_RAW_SCHOOLS)
assert {s["district_code"] for s in SCHOOLS} <= set(DISTRICT_CODES)
