# Data story: the intervention-impact showcase

Status: implemented in `datagen/` (seed-time) and `transform/dbt/`
(`gold.mart_intervention_impact`), per `docs/plans/phase-next.md` Stream B.
This note explains the narrative the generated data is designed to tell, the
mechanics behind it, and shows real numbers pulled from a seeded run so the
shape can be checked without a live warehouse.

## The story

Every school gets a `school_profile` archetype that sets its baseline
attendance/assessment level and how noisy it is month to month:

| archetype    | attendance bias | assessment bias (pts) | volatility |
|--------------|-----------------:|----------------------:|-----------:|
| `thriving`   | +0.05            | +8                     | low        |
| `steady`     |  0.00            |  0                     | medium     |
| `struggling` | −0.12            | −10                    | high       |
| `turnaround` | −0.12 (until ramp)| −10 (until ramp)      | high       |

A deterministic subset of `struggling` schools receive an **intervention**
(`sis.interventions`: `school_id`, `intervention_type`, `start_date`,
`description`) and are promoted to `turnaround` — the **treated** group.
The remaining `struggling` schools get no intervention row and stay the
**untreated, matched controls**. Both groups start from the same baseline
distribution, so any divergence after the intervention date is attributable
to the intervention, not to a different starting population — the
diff-in-differences setup the showcase mart is built to prove.

From `start_date`, a treated school's effective attendance propensity and
assessment ability get an additive **ramp**:

```
progress(t) = 1 - exp(-t / 4.5)          # t = months since start_date
attendance_lift = 0.14 * progress(t) * (1 + noise)
ability_lift     = 16   * progress(t) * (1 + noise)
```

`noise` is a per-(school, month) Gaussian (`sigma=0.18` relative to the
ramp), so the curve is a smooth saturating ramp with real month-to-month
wobble — **not a step function**. By month ~9-12 the treated school has
closed most of the gap to a `thriving` baseline; a control school shows no
such trend, only its usual seasonality + noise.

Generic, profile-independent seasonality (a small sine wave over the school
year) and school×month noise are applied to every school so the underlying
series never looks synthetic-flat even without an intervention.

## Real evidence (seed=42, scale=1.0, start_year=2025)

Generated purely in-memory (`edu_datagen.generate.generate_dataset`, no DB)
to check the shape before touching Postgres:

```
Schools by profile: thriving=3, steady=4, struggling=3, turnaround=2
Interventions:
  school_id=1  attendance_task_force  start=2025-07-08
  school_id=8  leadership_change      start=2025-06-23
```

Monthly attendance rate, three schools (treated school 1, its intervention
starts 2025-07-08; a matched untreated control, school 4; a `thriving`
reference, school 6):

| month   | TREATED (school 1) | CONTROL (school 4) | THRIVING (school 6) |
|---------|--------------------:|--------------------:|----------------------:|
| 2025-01 | 0.846 | 0.864 | 0.983 |
| 2025-02 | 0.871 | 0.816 | 0.985 |
| 2025-03 | 0.824 | 0.894 | 0.983 |
| 2025-04 | 0.881 | 0.882 | 0.979 |
| 2025-05 | 0.825 | 0.896 | 0.986 |
| 2025-06 | 0.835 | 0.889 | 0.978 |
| 2025-07 | 0.887 | 0.906 | 0.981 |  ← intervention starts 07-08 (school 1)
| 2025-08 | 0.858 | 0.878 | 0.976 |
| 2026-01 | 0.902 | 0.906 | 0.971 |
| 2026-02 | 0.950 | 0.882 | 0.983 |
| 2026-03 | 0.975 | 0.857 | 0.986 |
| 2026-04 | 0.959 | 0.865 | 0.980 |
| 2026-05 | 0.983 | 0.893 | 0.980 |
| 2026-06 | 0.979 | 0.870 | 0.967 |

Reading this: pre-intervention (Jan-Aug 2025), the treated and control
schools move together in the same struggling-band noise (~0.82-0.90) — a
believable "before" baseline, no early divergence. From ~6 months
post-intervention (2026-02 onward) the treated school climbs steadily to
0.95-0.98, converging on the `thriving` reference school, while the control
stays flat in the struggling band throughout. This is exactly the
pre/post-with-a-lag, noisy-not-stepped shape a diff-in-differences chart
needs.

Assessment average (0-100 scale), the three termly sittings this window
covers (2025 term 1 & 2, 2026 term 1 — see "Why only 3 assessment points"
below):

| sitting  | TREATED (school 1) | CONTROL (school 4) |
|----------|--------------------:|--------------------:|
| 2025-04  | 57.2 | 64.3 |
| 2025-08  | 50.2 | 50.3 |
| 2026-04  | 70.3 | 43.4 |

Assessment data is much noisier at this scale (one score per student per
sitting, averaged over ~100 students at one school) — the April 2025 and
August 2025 sittings (the latter only 1 month post-intervention, so
`progress(1) ≈ 0.20`) don't cleanly separate treated from control yet. By
April 2026 (~9-10 months post-intervention, `progress ≈ 0.9`) the treated
school is 27 points above the control and has recovered from its own
pre-intervention dip — the full-ramp signal has emerged from the noise, the
way a real termly-assessment story would.

## Why only 3 assessment points

`gen_assessments` seeds terms 1-2 of `start_year` (2025) and term 1 only of
`start_year + 1` (2026), matching `IN_PROGRESS_MAX_TERM` (the attendance
calendar for the second, "in-progress" academic year also stops at term 2 —
seeding a year-2 term-2 assessment, fixed at August 15, would land after the
in-progress attendance cutoff and break the "today is mid-year-2" narrative).
Real school systems assess a few times a year, not monthly — this is
termly-exam sparsity, not a generator shortcoming.
`gold.mart_intervention_impact.assessment_avg` is `NULL` in months without a
sitting; dashboards should render it as markers/steps, not interpolate.

## Mechanics reference

- `datagen/src/edu_datagen/profiles.py` — profile assignment, intervention
  selection, the ramp/seasonality/noise model (`school_time_effect`). Pure,
  deterministic (`detrand.rng_for`), unit-tested in
  `datagen/tests/test_profiles.py`.
- `datagen/src/edu_datagen/model.py` — wires `school_time_effect` into
  `attendance_row_for_day` (additive shift to per-student propensity) and
  `gen_assessment_results` (additive shift to per-student ability), both
  clamped to valid ranges.
- `datagen/src/edu_datagen/tick.py` / `db.py::school_context` — `tick`
  (incremental day-by-day CDC demo mode) continues the same story for any
  new days it adds, reading the persisted `school_profile` +
  `sis.interventions` back out of Postgres.
- `transform/dbt/models/staging/stg_sis__interventions.sql` +
  `transform/dbt/models/marts/mart_intervention_impact.sql` — the gold mart,
  to the frozen signature in `docs/plans/phase-next.md`.

## Regeneration

No live Azure Postgres was touched to produce this note (per Stream B
constraints) — the numbers above come from the pure in-memory generator.
To regenerate the full dataset against a real `sis` Postgres (local kind
stack or any Postgres reachable via `SIS_PG_*` env vars, see
`platform/contracts/platform-contract.md`):

```bash
cd datagen
uv run edu-datagen seed --seed 42 --scale 1.0 --start-year 2025 --drop
```

This executes `platform/contracts/source-schema.sql` (now 11 tables,
including `sis.interventions`) and inserts the full seeded dataset,
including `sis.schools.school_profile` and `sis.interventions`. Then run the
CDC ingest + `dbt build` (`just ingest && just dbt-build`, or
`dbt build --target databricks` on Azure) to land `bronze.schools` /
`bronze.interventions` and build `gold.mart_intervention_impact`.

To reproduce just the in-memory numbers in this note (no Postgres needed):

```bash
cd datagen
uv run python3 -c "
from edu_datagen.generate import generate_dataset
ds, _ = generate_dataset(seed=42, scale=1.0, start_year=2025)
print([s['school_profile'] for s in ds.schools])
print(ds.interventions)
"
```
