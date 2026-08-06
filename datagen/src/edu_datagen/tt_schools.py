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
"""

from __future__ import annotations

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

# (name, district_code, school_type, denomination, gender, prestige)
_RAW_SCHOOLS: list[tuple[str, str, str, str, str, bool]] = [
    # --- D-001 Port of Spain & Environs ---------------------------------
    ("Queen's Royal College", "D-001", "secondary", "Government", "boys", True),
    ("St. Mary's College", "D-001", "secondary", "Catholic", "boys", True),
    ("Fatima College", "D-001", "secondary", "Catholic", "boys", True),
    ("St. Joseph's Convent (Port of Spain)", "D-001", "secondary", "Catholic", "girls", True),
    ("Holy Name Convent", "D-001", "secondary", "Catholic", "girls", True),
    ("Bishop Anstey High School", "D-001", "secondary", "Anglican", "girls", True),
    ("Trinity College Moka", "D-001", "secondary", "Anglican", "boys", True),
    ("Diego Martin North Secondary", "D-001", "secondary", "Government", "coed", False),
    ("St. James Secondary", "D-001", "secondary", "Government", "coed", False),
    ("Success Laventille Secondary", "D-001", "secondary", "Government", "coed", False),
    ("Morvant Laventille Secondary", "D-001", "secondary", "Government", "coed", False),
    ("Mucurapo East Secondary", "D-001", "secondary", "Government", "coed", False),
    ("Tranquillity Government Primary", "D-001", "primary", "Government", "coed", False),
    ("Newtown Boys' RC", "D-001", "primary", "Catholic", "boys", False),
    ("Sacred Heart Boys' RC", "D-001", "primary", "Catholic", "boys", False),
    ("Rosary Boys' RC", "D-001", "primary", "Catholic", "boys", False),
    ("Nelson Street Boys' RC", "D-001", "primary", "Catholic", "boys", False),
    # --- D-002 St. George East -------------------------------------------
    ("Hillview College", "D-002", "secondary", "Anglican", "boys", True),
    ("St. Augustine Girls' High School", "D-002", "secondary", "Presbyterian", "girls", True),
    ("Lakshmi Girls' Hindu College", "D-002", "secondary", "Hindu", "girls", True),
    ("San Juan North Secondary", "D-002", "secondary", "Government", "coed", False),
    ("Barataria North Secondary", "D-002", "secondary", "Government", "coed", False),
    ("St. George's College", "D-002", "secondary", "Government", "coed", False),
    ("Arima North Secondary", "D-002", "secondary", "Government", "coed", False),
    ("El Dorado East Secondary", "D-002", "secondary", "Government", "coed", False),
    ("Curepe Presbyterian Primary", "D-002", "primary", "Presbyterian", "coed", False),
    ("Tunapuna Hindu Primary", "D-002", "primary", "Hindu", "coed", False),
    ("St. Augustine South Government Primary", "D-002", "primary", "Government", "coed", False),
    ("Arima Boys' Government Primary", "D-002", "primary", "Government", "boys", False),
    # --- D-003 North Eastern ----------------------------------------------
    ("Sangre Grande Secondary", "D-003", "secondary", "Government", "coed", False),
    ("Toco Secondary", "D-003", "secondary", "Government", "coed", False),
    ("Valencia Secondary", "D-003", "secondary", "Government", "coed", False),
    ("Guaico Presbyterian Primary", "D-003", "primary", "Presbyterian", "coed", False),
    ("Toco RC Primary", "D-003", "primary", "Catholic", "coed", False),
    ("Sangre Grande Government Primary", "D-003", "primary", "Government", "coed", False),
    # --- D-004 Caroni --------------------------------------------------
    ("Presentation College Chaguanas", "D-004", "secondary", "Catholic", "boys", True),
    ("Vishnu Boys' Hindu College", "D-004", "secondary", "Hindu", "boys", True),
    ("Chaguanas North Secondary", "D-004", "secondary", "Government", "coed", False),
    ("Carapichaima East Secondary", "D-004", "secondary", "Government", "coed", False),
    ("Couva East Secondary", "D-004", "secondary", "Government", "coed", False),
    ("Waterloo Secondary", "D-004", "secondary", "Government", "coed", False),
    ("Montrose Government Primary", "D-004", "primary", "Government", "coed", False),
    ("Chaguanas Government Primary", "D-004", "primary", "Government", "coed", False),
    ("Felicity Hindu Primary", "D-004", "primary", "Hindu", "coed", False),
    ("Exchange Presbyterian Primary", "D-004", "primary", "Presbyterian", "coed", False),
    # --- D-005 Victoria --------------------------------------------------
    ("Naparima College", "D-005", "secondary", "Presbyterian", "boys", True),
    ("Naparima Girls' High School", "D-005", "secondary", "Presbyterian", "girls", True),
    ("Presentation College San Fernando", "D-005", "secondary", "Catholic", "boys", True),
    ("St. Joseph's Convent San Fernando", "D-005", "secondary", "Catholic", "girls", True),
    ("ASJA Boys' College San Fernando", "D-005", "secondary", "Muslim", "boys", True),
    ("ASJA Girls' College San Fernando", "D-005", "secondary", "Muslim", "girls", True),
    ("Princes Town West Secondary", "D-005", "secondary", "Government", "coed", False),
    ("Barrackpore East Secondary", "D-005", "secondary", "Government", "coed", False),
    ("Grant Memorial Presbyterian Primary", "D-005", "primary", "Presbyterian", "coed", False),
    ("San Fernando Boys' Government Primary", "D-005", "primary", "Government", "boys", False),
    ("Marabella Government Primary", "D-005", "primary", "Government", "coed", False),
    # --- D-006 St. Patrick -------------------------------------------------
    ("Shiva Boys' Hindu College", "D-006", "secondary", "Hindu", "boys", True),
    ("Siparia West Secondary", "D-006", "secondary", "Government", "coed", False),
    ("Fyzabad Secondary", "D-006", "secondary", "Government", "coed", False),
    ("Point Fortin East Secondary", "D-006", "secondary", "Government", "coed", False),
    ("Cedros Secondary", "D-006", "secondary", "Government", "coed", False),
    ("Point Fortin RC Primary", "D-006", "primary", "Catholic", "coed", False),
    ("Siparia Union Presbyterian Primary", "D-006", "primary", "Presbyterian", "coed", False),
    # --- D-007 South Eastern -----------------------------------------------
    ("Rio Claro West Secondary", "D-007", "secondary", "Government", "coed", False),
    ("Mayaro Secondary", "D-007", "secondary", "Government", "coed", False),
    ("Moruga Secondary", "D-007", "secondary", "Government", "coed", False),
    ("Mayaro Government Primary", "D-007", "primary", "Government", "coed", False),
    ("Rio Claro Hindu Primary", "D-007", "primary", "Hindu", "coed", False),
    # --- D-008 Tobago --------------------------------------------------
    ("Bishop's High School", "D-008", "secondary", "Anglican", "coed", True),
    ("Scarborough Secondary", "D-008", "secondary", "Government", "coed", False),
    ("Signal Hill Secondary", "D-008", "secondary", "Government", "coed", False),
    ("Speyside High School", "D-008", "secondary", "Government", "coed", False),
    ("Scarborough Methodist Primary", "D-008", "primary", "Methodist", "coed", False),
    ("Moriah Government Primary", "D-008", "primary", "Government", "coed", False),
    ("Roxborough Anglican Primary", "D-008", "primary", "Anglican", "coed", False),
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
    }
    for i, (name, district_code, school_type, denomination, gender, prestige) in enumerate(
        _RAW_SCHOOLS, start=1
    )
]

SCHOOL_BY_CODE: dict[str, dict[str, object]] = {s["code"]: s for s in SCHOOLS}

assert len(SCHOOLS) == len(_RAW_SCHOOLS)
assert {s["district_code"] for s in SCHOOLS} <= set(DISTRICT_CODES)
