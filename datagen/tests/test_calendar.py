from __future__ import annotations

from datetime import date

from edu_datagen.calendar_util import term_calendar


def test_term_calendar_has_150_weekdays_split_into_3_terms_of_50():
    cal = term_calendar(2025)
    assert len(cal) == 150
    for d, _term in cal:
        assert d.weekday() < 5  # Mon-Fri only
    terms = {}
    for _d, t in cal:
        terms[t] = terms.get(t, 0) + 1
    assert terms == {1: 50, 2: 50, 3: 50}


def test_term_calendar_is_deterministic():
    assert term_calendar(2025) == term_calendar(2025)


def test_term_calendar_as_of_truncates():
    cal = term_calendar(2026)
    midpoint = cal[74][0]  # ~ half way through
    truncated = term_calendar(2026, as_of=midpoint)
    assert all(d <= midpoint for d, _t in truncated)
    assert len(truncated) < len(cal)


def test_term_calendar_dates_strictly_increasing():
    cal = term_calendar(2025)
    dates = [d for d, _t in cal]
    assert dates == sorted(dates)
    assert len(set(dates)) == len(dates)


def test_term_calendar_starts_in_january():
    cal = term_calendar(2025)
    assert cal[0][0] >= date(2025, 1, 1)
