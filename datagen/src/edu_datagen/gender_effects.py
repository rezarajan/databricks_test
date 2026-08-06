"""Gender realism (docs/analytics-catalog.md overhaul brief, requirement 3):
girls get a small believable attendance + English-score edge; boys draw
assessment scores from a slightly wider noise band. Pure, deterministic,
DB-free -- consumed by `model.py` and exercised directly by
`tests/test_gender_effects.py`.

These are additive/parametric effects layered on top of each student's own
baseline propensity/ability (model.student_propensity / student_ability) and
the school's narrative-profile effect (profiles.school_time_effect); they do
not replace either.
"""

from __future__ import annotations

# Attendance: girls average ~+1.5 percentage points vs boys (nation-wide
# T&T attendance data shows a small, persistent gap in this direction).
GENDER_ATTENDANCE_BUMP_F = 0.015

# Assessment: girls average ~+3 percentage points on English specifically
# (the gender gap is largest in literacy-heavy subjects; math/science are
# left at parity here).
GENDER_ENGLISH_SCORE_BUMP_F = 3.0

# Score noise (standard deviation, 0-100 scale): boys draw from a wider
# band than girls, a smaller-than-mean-gap but well-documented variance
# difference; 'X'/unknown gender gets the original flat baseline.
GENDER_SCORE_SIGMA_F = 5.0
GENDER_SCORE_SIGMA_M = 7.0
GENDER_SCORE_SIGMA_DEFAULT = 6.0


def gender_attendance_bump(gender: str | None) -> float:
    """Additive attendance-propensity delta for `gender` (None/'X' => 0)."""
    return GENDER_ATTENDANCE_BUMP_F if gender == "F" else 0.0


def gender_score_bump(subject: str, gender: str | None) -> float:
    """Additive assessment-score delta (0-100 scale) for `gender` on
    `subject`. Only English carries a gender gap; other subjects are 0."""
    if subject == "english" and gender == "F":
        return GENDER_ENGLISH_SCORE_BUMP_F
    return 0.0


def gender_score_sigma(gender: str | None) -> float:
    """Assessment-score noise standard deviation for `gender`."""
    if gender == "M":
        return GENDER_SCORE_SIGMA_M
    if gender == "F":
        return GENDER_SCORE_SIGMA_F
    return GENDER_SCORE_SIGMA_DEFAULT
