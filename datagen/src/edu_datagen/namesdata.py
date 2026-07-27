"""Small, fixed name/region/subject lists used instead of a Faker dependency.

Determinism requirement (see docs/validation/agent-briefs/B-datagen.md): all
"random" choices are driven by seeded `random.Random` instances, so plain
lists indexed via `rng.choice`/`rng.sample` are sufficient and keep the
dependency surface minimal.
"""

from __future__ import annotations

FIRST_NAMES_F = [
    "Amara",
    "Zuri",
    "Layla",
    "Fatima",
    "Chloe",
    "Grace",
    "Aisha",
    "Nadia",
    "Priya",
    "Sofia",
    "Maya",
    "Elena",
    "Naomi",
    "Keisha",
    "Ingrid",
    "Wanjiru",
    "Thandiwe",
    "Aaliyah",
    "Yara",
    "Ines",
]

FIRST_NAMES_M = [
    "Kwame",
    "Liam",
    "Daniel",
    "Amir",
    "Noah",
    "Tariq",
    "Sipho",
    "Marcus",
    "Elias",
    "Jabari",
    "Omar",
    "Victor",
    "Kofi",
    "Nathan",
    "Rohan",
    "Sebastian",
    "Femi",
    "Isaac",
    "Diego",
    "Malik",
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
    "Okafor",
    "Mwangi",
    "Silva",
    "Johnson",
    "Patel",
    "Nkosi",
    "Rahman",
    "Diallo",
    "Costa",
    "Osei",
    "Ferreira",
    "Abara",
    "Kariuki",
    "Haile",
    "Chowdhury",
    "Mensah",
    "Dube",
    "Adeyemi",
    "Banda",
    "Kamau",
    "Santos",
    "Owusu",
    "Nyambura",
    "Hassan",
    "Lopez",
]

# Exactly four regions exist; only three districts are seeded at scale 1.0
# per the brief ("3 districts (4 regions available)").
REGIONS = ["North", "South", "East", "West"]

SUBJECTS = ["mathematics", "english", "science"]

SCHOOL_TYPES = ["primary", "secondary", "combined"]

GRADE_RANGES: dict[str, range] = {
    "primary": range(1, 7),  # grades 1-6
    "secondary": range(7, 14),  # grades 7-13
    "combined": range(1, 14),  # grades 1-13
}

ATTENDANCE_VALID_STATUSES = ["P", "A", "L", "E"]

SECTION_LETTERS = ["A", "B", "C", "D"]
