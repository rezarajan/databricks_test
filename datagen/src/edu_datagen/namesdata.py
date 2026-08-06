"""Small, fixed name/subject lists used instead of a Faker dependency.

Determinism requirement (see docs/validation/agent-briefs/B-datagen.md): all
"random" choices are driven by seeded `random.Random` instances, so plain
lists indexed via `rng.choice`/`rng.sample` are sufficient and keep the
dependency surface minimal.

Names reflect Trinidad & Tobago's Afro-, Indo-, and mixed-heritage naming
diversity (docs/analytics-catalog.md overhaul brief, requirement 3). Real
school/district reference data lives in `tt_schools.py`.
"""

from __future__ import annotations

FIRST_NAMES_F = [
    # Afro-Trinidadian
    "Keisha",
    "Shanice",
    "Alicia",
    "Kadesha",
    "Renee",
    "Simone",
    "Ayanna",
    "Chantel",
    "Kimberly",
    "Latoya",
    "Michelle",
    "Denise",
    # Indo-Trinidadian
    "Priya",
    "Anjali",
    "Radha",
    "Sunita",
    "Rekha",
    "Indira",
    "Meera",
    "Devika",
    "Shivani",
    "Vidya",
    # Mixed-heritage / broadly Caribbean
    "Alyssa",
    "Kayla",
    "Chloe",
    "Amara",
    "Zara",
    "Ines",
    "Naomi",
    "Sofia",
]

FIRST_NAMES_M = [
    # Afro-Trinidadian
    "Kwame",
    "Jerome",
    "Marlon",
    "Andre",
    "Dwayne",
    "Kelvin",
    "Akil",
    "Shaquille",
    "Junior",
    "Malachi",
    "Devon",
    "Terrence",
    # Indo-Trinidadian
    "Ravi",
    "Vishnu",
    "Anand",
    "Suresh",
    "Vikram",
    "Rajesh",
    "Deo",
    "Arjun",
    "Ramesh",
    "Nikhil",
    # Mixed-heritage / broadly Caribbean
    "Liam",
    "Isaiah",
    "Nathan",
    "Sebastian",
    "Elias",
    "Diego",
    "Noah",
    "Marcus",
]

FIRST_NAMES_X = [
    "Ari",
    "Rowan",
    "Quinn",
    "Sage",
    "Zion",
    "Kai",
    "Remy",
    "Nia",
    "Eli",
    "Toby",
]

LAST_NAMES = [
    # Afro-Trinidadian
    "Baptiste",
    "Charles",
    "Alexander",
    "Phillip",
    "Bernard",
    "Joseph",
    "Compton",
    "Regis",
    "Douglas",
    "Mitchell",
    "Cummings",
    "Pierre",
    # Indo-Trinidadian
    "Maharaj",
    "Ramnarine",
    "Singh",
    "Persad",
    "Sookdeo",
    "Ramkissoon",
    "Mahabir",
    "Ramlogan",
    "Deosaran",
    "Bissoon",
    "Rampersad",
    "Seetahal",
    # Mixed-heritage / broadly Caribbean & Portuguese/Chinese/Syrian-Lebanese
    # minorities represented in T&T
    "Rodriguez",
    "De Silva",
    "Lai Fook",
    "Hadeed",
    "Sabga",
    "Wong",
    "Ferreira",
    "Gomez",
]

# The 3 termly assessment cycles per academic year (calendar-year style, see
# calendar_util.term_calendar).
SUBJECTS = ["mathematics", "english", "science", "social_studies"]

GRADE_RANGES: dict[str, range] = {
    "primary": range(1, 8),  # Infants 1-2 + Std 1-5 -> grade_level 1..7
    "secondary": range(8, 14),  # Forms 1-6 -> grade_level 8..13
}

# Display label for each grade_level, per school_type (source-schema.sql
# comment: grade_level 1..13, "form" in some systems). class_name = label +
# section letter, e.g. "Std 3A" / "Form 3A" / "Infants 1A".
PRIMARY_GRADE_LABELS: dict[int, str] = {
    1: "Infants 1",
    2: "Infants 2",
    3: "Std 1",
    4: "Std 2",
    5: "Std 3",
    6: "Std 4",
    7: "Std 5",
}
SECONDARY_GRADE_LABELS: dict[int, str] = {
    8: "Form 1",
    9: "Form 2",
    10: "Form 3",
    11: "Form 4",
    12: "Form 5",
    13: "Form 6",
}

# Typical age (years) at the start of the academic year for each grade_level
# -- drives believable date_of_birth generation.
AGE_AT_GRADE_START: dict[int, int] = {
    1: 5,
    2: 6,
    3: 7,
    4: 8,
    5: 9,
    6: 10,
    7: 11,
    8: 12,
    9: 13,
    10: 14,
    11: 15,
    12: 16,
    13: 17,
}


def grade_label(school_type: str, grade_level: int) -> str:
    """Display label for a grade_level within a school_type, e.g. 'Std 3'
    or 'Form 3' -- see PRIMARY_GRADE_LABELS / SECONDARY_GRADE_LABELS."""
    labels = PRIMARY_GRADE_LABELS if school_type == "primary" else SECONDARY_GRADE_LABELS
    return labels[grade_level]


ATTENDANCE_VALID_STATUSES = ["P", "A", "L", "E"]

SECTION_LETTERS = ["A", "B", "C", "D"]
