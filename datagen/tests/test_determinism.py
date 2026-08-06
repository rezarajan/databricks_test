"""Determinism: same seed => same first-N generated entities, every run.

Most tests here use a small `--scale` (a few hundred students): determinism
is a property that holds at any population size, and proving it at scale=1.0
(~20k students, ~4.3M attendance rows -- see docs/analytics-catalog.md
overhaul brief targets) would make the suite take minutes. Exactly one test,
`test_scale_one_matches_brief_targets`, exercises the real full-scale build
to pin the actual target counts.
"""

from __future__ import annotations

from edu_datagen.detrand import rng_for
from edu_datagen.generate import generate_dataset
from edu_datagen.model import build_dataset
from edu_datagen.tt_schools import SCHOOLS

FAST_SCALE = 0.05


def test_rng_for_is_deterministic_and_key_sensitive():
    a1 = rng_for(42, "students")
    a2 = rng_for(42, "students")
    assert [a1.random() for _ in range(10)] == [a2.random() for _ in range(10)]

    b = rng_for(42, "schools")
    assert [rng_for(42, "students").random() for _ in range(5)] != [b.random() for _ in range(5)]


def test_build_dataset_same_seed_same_row_counts():
    ds1 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    assert ds1.row_counts() == ds2.row_counts()


def test_build_dataset_same_seed_identical_districts_and_schools():
    ds1 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    assert ds1.districts == ds2.districts
    assert ds1.schools == ds2.schools


def test_build_dataset_same_seed_identical_first_n_students():
    ds1 = build_dataset(seed=7, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=7, scale=FAST_SCALE, start_year=2025)
    assert ds1.students[:50] == ds2.students[:50]
    assert ds1.enrollments[:50] == ds2.enrollments[:50]


def test_build_dataset_different_seed_differs():
    ds1 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=43, scale=FAST_SCALE, start_year=2025)
    assert ds1.students[:20] != ds2.students[:20]


def test_generate_dataset_full_pipeline_deterministic():
    ds1, defects1 = generate_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2, defects2 = generate_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    assert ds1.row_counts() == ds2.row_counts()
    assert defects1 == defects2
    assert ds1.dq_injected_defects == ds2.dq_injected_defects


def test_scale_affects_population_size():
    ds_small = build_dataset(seed=42, scale=0.02, start_year=2025)
    ds_big = build_dataset(seed=42, scale=0.3, start_year=2025)
    assert len(ds_small.students) < len(ds_big.students)
    assert len(ds_small.schools) <= len(ds_big.schools)


def test_scale_one_matches_brief_targets():
    # The one full-scale (~20k student, ~75 real school) build in the suite
    # -- see module docstring.
    ds = build_dataset(seed=42, scale=1.0, start_year=2025)
    # Real T&T reference data (tt_schools.py): all 8 MoE districts, every
    # real school in the authoritative catalogue.
    assert len(ds.districts) == 8
    assert len(ds.schools) == len(SCHOOLS)
    assert len(ds.students) == 20_000
    # 2 terms x 4 subjects (year 1) + 1 term x 4 subjects (year 2, in-progress
    # -- see model.build_dataset for why only term 1 is seeded for year 2).
    assert len(ds.assessments) == 12


def test_build_dataset_same_seed_identical_profiles_and_interventions():
    ds1 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    assert [s["school_profile"] for s in ds1.schools] == [s["school_profile"] for s in ds2.schools]
    assert ds1.interventions == ds2.interventions


def test_build_dataset_same_seed_identical_attendance_and_assessment_results():
    ds1 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    ds2 = build_dataset(seed=42, scale=FAST_SCALE, start_year=2025)
    assert ds1.attendance_events == ds2.attendance_events
    assert ds1.assessment_results == ds2.assessment_results
