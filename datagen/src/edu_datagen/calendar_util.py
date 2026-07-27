"""School-day calendar generation.

`academic_year` is calendar-year style (e.g. "2025", see source-schema.sql).
Each academic year has 3 terms of 50 school days each (weekdays only) = 150
school days/year, with a 2-week gap between terms. This is pure date-math,
seed-independent, and fully deterministic.
"""

from __future__ import annotations

from datetime import date, timedelta

DAYS_PER_TERM = 50
N_TERMS = 3
TERM_GAP_DAYS = 14


def term_calendar(
    academic_year: int,
    start_date: date | None = None,
    days_per_term: int = DAYS_PER_TERM,
    n_terms: int = N_TERMS,
    term_gap_days: int = TERM_GAP_DAYS,
    as_of: date | None = None,
) -> list[tuple[date, int]]:
    """Return [(date, term_number)] weekday school days for one academic year.

    If `as_of` is given, dates after it are dropped (an in-progress year).
    """
    if start_date is None:
        start_date = date(academic_year, 1, 6)

    out: list[tuple[date, int]] = []
    cursor = start_date
    for term in range(1, n_terms + 1):
        collected = 0
        d = cursor
        while collected < days_per_term:
            if d.weekday() < 5:  # Mon-Fri
                out.append((d, term))
                collected += 1
            d += timedelta(days=1)
        cursor = d + timedelta(days=term_gap_days)

    if as_of is not None:
        out = [(d, t) for (d, t) in out if d <= as_of]

    return out
