-- Canonical operational source schema: Student Information System (SIS).
-- This is THE contract between datagen, ingestion, and dbt sources.
-- Target: PostgreSQL 16, database `sis`, schema `sis`.
-- Any change here requires updating: datagen models, ingestion table list,
-- transform/dbt sources.yml, and platform/contracts/cdc-envelope.md.

CREATE SCHEMA IF NOT EXISTS sis;

CREATE TABLE sis.districts (
    district_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    district_code TEXT NOT NULL,          -- natural key, e.g. 'D-001'
    district_name TEXT NOT NULL,
    region        TEXT NOT NULL,          -- 'Trinidad' | 'Tobago'
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sis.schools (
    school_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    school_code TEXT NOT NULL,            -- natural key, e.g. 'S-0001'
    school_name TEXT NOT NULL,
    -- Intentionally NOT a foreign key: DQ case "inconsistent school/district
    -- mapping" requires rows referencing districts that disagree with
    -- sis.school_district_map.
    district_id BIGINT NOT NULL,
    school_type TEXT NOT NULL,            -- 'primary' | 'secondary' | 'combined'
    -- Narrative archetype driving baseline attendance/assessment level +
    -- volatility (datagen "believable story" feature): 'thriving' | 'steady'
    -- | 'struggling' | 'turnaround'. A 'turnaround' school is a formerly
    -- 'struggling' school that received an intervention (see
    -- sis.interventions) and is on a gradual post-intervention improvement
    -- ramp; matched 'struggling' schools with no intervention row are the
    -- untreated controls.
    school_profile TEXT NOT NULL,
    -- School board/denomination (T&T reality: Government + denominational
    -- boards). e.g. 'Government' | 'Catholic' | 'Anglican' | 'Presbyterian'
    -- | 'Hindu' | 'Muslim' | 'Seventh-day Adventist' | 'Private'.
    denomination TEXT NOT NULL,
    -- Approximate campus coordinates (WGS84, town-level accuracy). School
    -- locations are institutional facts, NOT PII.
    latitude    DOUBLE PRECISION NOT NULL,
    longitude   DOUBLE PRECISION NOT NULL,
    opened_on   DATE NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Secondary administrative mapping maintained by a different "department".
-- Deliberately allowed to disagree with schools.district_id (DQ case).
CREATE TABLE sis.school_district_map (
    school_id   BIGINT NOT NULL,
    district_id BIGINT NOT NULL,
    valid_from  DATE NOT NULL,
    PRIMARY KEY (school_id, valid_from)
);

CREATE TABLE sis.students (
    student_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_code TEXT,                    -- natural key; NULLABLE on purpose (DQ case: missing identifier)
    first_name   TEXT NOT NULL,
    last_name    TEXT NOT NULL,
    date_of_birth DATE NOT NULL,
    gender       TEXT NOT NULL,           -- 'F' | 'M' | 'X'
    -- Student home coordinates (WGS84). **PII.** Bronze/silver preserve them
    -- verbatim (source fidelity), but they are admin-only there (schema
    -- grants) and NEVER surface in gold/pub at student grain -- gold carries
    -- only derived distances/flags and k-suppressed (>=5 students) H3-cell
    -- aggregates. See docs/analytics-catalog.md (geo/PII section).
    home_latitude  DOUBLE PRECISION NOT NULL,
    home_longitude DOUBLE PRECISION NOT NULL,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sis.classes (
    class_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    school_id     BIGINT NOT NULL,        -- logical FK to sis.schools (unenforced)
    academic_year TEXT NOT NULL,          -- e.g. '2025' (calendar-year style)
    grade_level   INT NOT NULL,           -- 1..13 ("form" in some systems)
    class_name    TEXT NOT NULL,          -- e.g. 'Form 3A'
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sis.enrollments (
    enrollment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id    BIGINT NOT NULL,        -- logical FK (unenforced; orphan DQ case)
    school_id     BIGINT NOT NULL,
    class_id      BIGINT NOT NULL,
    academic_year TEXT NOT NULL,
    enrolled_on   DATE NOT NULL,
    withdrawn_on  DATE,                   -- NULL while active
    status        TEXT NOT NULL,          -- 'active' | 'withdrawn' | 'transferred' | 'graduated'
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sis.attendance_events (
    attendance_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id      BIGINT NOT NULL,      -- logical FK (unenforced; orphan DQ case)
    class_id        BIGINT NOT NULL,
    school_id       BIGINT NOT NULL,
    attendance_date DATE NOT NULL,
    status          TEXT NOT NULL,        -- valid: 'P','A','L','E'; invalid values injected on purpose
    recorded_at     TIMESTAMPTZ NOT NULL, -- may lag attendance_date (late-arriving DQ case)
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sis.assessments (
    assessment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    assessment_code TEXT NOT NULL,        -- e.g. 'MATH-2025-T1'
    assessment_name TEXT NOT NULL,
    subject       TEXT NOT NULL,          -- 'mathematics' | 'english' | 'science' | 'social_studies'
    academic_year TEXT NOT NULL,
    term          INT NOT NULL,           -- 1..3
    max_score     NUMERIC(6,2) NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sis.assessment_results (
    result_id     BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    assessment_id BIGINT NOT NULL,        -- logical FK (unenforced)
    student_id    BIGINT NOT NULL,        -- logical FK (unenforced; orphan DQ case)
    school_id     BIGINT NOT NULL,
    score         NUMERIC(6,2),           -- NULL = registered but did not sit (participation metric)
    result_date   DATE NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Intervention-impact showcase (docs/plans/phase-next.md, Stream B): one row
-- per school-level intervention event. Only a subset of 'struggling' schools
-- get a row here (they become 'turnaround'/treated in sis.schools); matched
-- 'struggling' schools with no row here are the untreated controls. Feeds
-- gold.mart_intervention_impact via stg_sis__interventions.
CREATE TABLE sis.interventions (
    intervention_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    school_id         BIGINT NOT NULL,    -- logical FK to sis.schools (unenforced, consistent with other sis.* tables)
    -- Named programme (docs/analytics-catalog.md §5): 'Literacy Boost T&T' |
    -- 'Attendance Matters' | 'School Feeding Plus' | 'STEM Uplift' |
    -- 'Guidance Plus'. Dashboards show the name; `description` carries the
    -- one-line programme summary.
    intervention_name TEXT NOT NULL,
    intervention_type TEXT NOT NULL,      -- programme category: 'literacy' | 'attendance' | 'nutrition' | 'curriculum' | 'social_emotional'
    start_date        DATE NOT NULL,      -- date the intervention began; post-intervention lift ramps up gradually from here
    description       TEXT NOT NULL,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Ground-truth log of every deliberately injected data-quality defect.
-- Written by datagen, ingested to bronze like any other table, and used by
-- validation to prove defects are surfaced (never silently corrected).
CREATE TABLE sis.dq_injected_defects (
    defect_id   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    defect_type TEXT NOT NULL,   -- duplicate_record | missing_identifier | invalid_attendance_status | orphaned_fk | late_arriving | district_mismatch
    table_name  TEXT NOT NULL,   -- e.g. 'sis.attendance_events'
    record_pk   TEXT NOT NULL,   -- surrogate PK of the defective row, as text
    note        TEXT,
    injected_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Duplicate-record DQ case: datagen inserts rows that duplicate natural keys
-- (student_code, (student_id, attendance_date, class_id), etc.) as distinct
-- surrogate-key rows. No unique constraints exist on natural keys on purpose.
