"""Gender realism direction tests (docs/analytics-catalog.md requirement 3).
Pure, no DB."""

from __future__ import annotations

from edu_datagen.gender_effects import (
    gender_attendance_bump,
    gender_score_bump,
    gender_score_sigma,
)


def test_girls_get_a_small_positive_attendance_edge():
    assert gender_attendance_bump("F") > 0
    assert gender_attendance_bump("F") == 0.015


def test_boys_and_unknown_gender_get_no_attendance_bump():
    assert gender_attendance_bump("M") == 0
    assert gender_attendance_bump("X") == 0
    assert gender_attendance_bump(None) == 0


def test_girls_get_an_english_score_edge():
    assert gender_score_bump("english", "F") > 0
    assert gender_score_bump("english", "F") == 3.0


def test_no_gender_score_bump_outside_english():
    assert gender_score_bump("mathematics", "F") == 0
    assert gender_score_bump("science", "F") == 0
    assert gender_score_bump("social_studies", "F") == 0


def test_boys_get_no_english_score_bump():
    assert gender_score_bump("english", "M") == 0
    assert gender_score_bump("english", None) == 0


def test_boys_have_higher_score_variance_than_girls():
    assert gender_score_sigma("M") > gender_score_sigma("F")


def test_unknown_gender_uses_default_sigma_between_f_and_m():
    assert gender_score_sigma("F") < gender_score_sigma(None) < gender_score_sigma("M")
    assert gender_score_sigma("X") == gender_score_sigma(None)
