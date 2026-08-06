"""Postgres I/O: schema bootstrap, dataset inserts, and read helpers for
`tick`/`summary`.

Everything DB-specific lives here on purpose, so `model.py`/`defects.py`/
`generate.py` stay pure and unit-testable without Postgres.
"""

from __future__ import annotations

from pathlib import Path

import psycopg

from edu_datagen.config import PgConfig
from edu_datagen.model import TABLE_ORDER, Dataset

# platform/contracts/source-schema.sql is the single source of truth for all
# 10 canonical sis.* tables, including sis.dq_injected_defects (per
# platform-contract.md). We execute it verbatim rather than duplicating DDL
# here.
_REPO_ROOT = Path(__file__).resolve().parents[3]
SOURCE_SCHEMA_PATH = _REPO_ROOT / "platform" / "contracts" / "source-schema.sql"

TABLE_COLUMNS: dict[str, tuple[list[str], bool]] = {
    "districts": (
        ["district_id", "district_code", "district_name", "region", "created_at", "updated_at"],
        True,
    ),
    "schools": (
        [
            "school_id",
            "school_code",
            "school_name",
            "district_id",
            "school_type",
            "school_profile",
            "denomination",
            "latitude",
            "longitude",
            "opened_on",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "school_district_map": (["school_id", "district_id", "valid_from"], False),
    "interventions": (
        [
            "intervention_id",
            "school_id",
            "intervention_name",
            "intervention_type",
            "start_date",
            "description",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "students": (
        [
            "student_id",
            "student_code",
            "first_name",
            "last_name",
            "date_of_birth",
            "gender",
            "home_latitude",
            "home_longitude",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "classes": (
        [
            "class_id",
            "school_id",
            "academic_year",
            "grade_level",
            "class_name",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "enrollments": (
        [
            "enrollment_id",
            "student_id",
            "school_id",
            "class_id",
            "academic_year",
            "enrolled_on",
            "withdrawn_on",
            "status",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "attendance_events": (
        [
            "attendance_id",
            "student_id",
            "class_id",
            "school_id",
            "attendance_date",
            "status",
            "recorded_at",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "assessments": (
        [
            "assessment_id",
            "assessment_code",
            "assessment_name",
            "subject",
            "academic_year",
            "term",
            "max_score",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "assessment_results": (
        [
            "result_id",
            "assessment_id",
            "student_id",
            "school_id",
            "score",
            "result_date",
            "created_at",
            "updated_at",
        ],
        True,
    ),
    "dq_injected_defects": (
        ["defect_id", "defect_type", "table_name", "record_pk", "note", "injected_at"],
        True,
    ),
}

PK_COLUMN = {
    "districts": "district_id",
    "schools": "school_id",
    "interventions": "intervention_id",
    "students": "student_id",
    "classes": "class_id",
    "enrollments": "enrollment_id",
    "attendance_events": "attendance_id",
    "assessments": "assessment_id",
    "assessment_results": "result_id",
    "dq_injected_defects": "defect_id",
}


def connect(cfg: PgConfig) -> psycopg.Connection:
    return psycopg.connect(cfg.dsn)


def ensure_schema(conn: psycopg.Connection, drop: bool = False) -> None:
    ddl_path = SOURCE_SCHEMA_PATH
    if not ddl_path.exists():
        raise FileNotFoundError(f"source-schema.sql not found at {ddl_path}")
    ddl_text = ddl_path.read_text()

    with conn.cursor() as cur:
        if drop:
            cur.execute("DROP SCHEMA IF EXISTS sis CASCADE;")
        for statement in _split_statements(ddl_text):
            cur.execute(statement)
        # Databricks Lakebase migration (wire-compatible Postgres 17):
        # Change Data Feed needs the full old row image on UPDATE/DELETE to
        # capture changed/deleted column values, which plain Postgres only
        # provides with REPLICA IDENTITY FULL (default identity is
        # PK-columns-only). Harmless no-op cost on vanilla Postgres 16 (no
        # CDF there), so applied unconditionally to every sis.* table.
        for table in TABLE_ORDER:
            cur.execute(f"ALTER TABLE sis.{table} REPLICA IDENTITY FULL;")
    conn.commit()


def _strip_line_comments(sql_text: str) -> str:
    """Remove `-- ...` line comments. Some contract DDL comments contain a
    literal semicolon (e.g. "NULLABLE on purpose (DQ case: missing
    identifier)" preceded by "-- natural key;"), which would otherwise
    confuse a naive semicolon split."""
    out_lines = []
    for line in sql_text.splitlines():
        idx = line.find("--")
        out_lines.append(line[:idx] if idx != -1 else line)
    return "\n".join(out_lines)


def _split_statements(sql_text: str) -> list[str]:
    """Split on top-level semicolons after stripping line comments. The
    contract DDL has no dollar-quoted bodies, so this is safe here."""
    statements = []
    for chunk in _strip_line_comments(sql_text).split(";"):
        stmt = chunk.strip()
        if stmt:
            statements.append(stmt)
    return statements


def insert_dataset(conn: psycopg.Connection, ds: Dataset) -> dict[str, int]:
    inserted: dict[str, int] = {}
    with conn.cursor() as cur:
        for table in TABLE_ORDER:
            rows: list[dict] = getattr(ds, table)
            inserted[table] = len(rows)
            if not rows:
                continue
            cols, has_identity = TABLE_COLUMNS[table]
            col_list = ", ".join(cols)
            placeholders = ", ".join(["%s"] * len(cols))
            overriding = "OVERRIDING SYSTEM VALUE " if has_identity else ""
            sql = f"INSERT INTO sis.{table} ({col_list}) {overriding}VALUES ({placeholders})"
            values = [tuple(row[c] for c in cols) for row in rows]
            cur.executemany(sql, values)

        for table, pk in PK_COLUMN.items():
            cur.execute(
                f"SELECT setval(pg_get_serial_sequence(%s, %s), "
                f"COALESCE((SELECT MAX({pk}) FROM sis.{table}), 1))",
                (f"sis.{table}", pk),
            )
    conn.commit()
    return inserted


def max_ids(conn: psycopg.Connection) -> dict[str, int]:
    out = {}
    with conn.cursor() as cur:
        for table, pk in PK_COLUMN.items():
            cur.execute(f"SELECT COALESCE(MAX({pk}), 0) FROM sis.{table}")
            (max_id,) = cur.fetchone()
            out[table] = max_id
    return out


def row_counts(conn: psycopg.Connection) -> dict[str, int]:
    out = {}
    with conn.cursor() as cur:
        for table in TABLE_ORDER:
            cur.execute(f"SELECT COUNT(*) FROM sis.{table}")
            (n,) = cur.fetchone()
            out[table] = n
    return out


def defect_counts(conn: psycopg.Connection) -> dict[str, int]:
    out = {}
    with conn.cursor() as cur:
        cur.execute(
            "SELECT defect_type, COUNT(*) FROM sis.dq_injected_defects GROUP BY defect_type "
            "ORDER BY defect_type"
        )
        for defect_type, n in cur.fetchall():
            out[defect_type] = n
    return out


def latest_academic_year(conn: psycopg.Connection) -> str | None:
    with conn.cursor() as cur:
        cur.execute("SELECT MAX(academic_year) FROM sis.enrollments")
        (year,) = cur.fetchone()
        return year


def last_attendance_date(conn: psycopg.Connection, academic_year: str):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT MAX(attendance_date) FROM sis.attendance_events ae "
            "JOIN sis.enrollments e ON e.student_id = ae.student_id "
            "WHERE e.academic_year = %s",
            (academic_year,),
        )
        (d,) = cur.fetchone()
        return d


def active_enrollments(conn: psycopg.Connection, academic_year: str) -> list[dict]:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT enrollment_id, student_id, school_id, class_id, enrolled_on, withdrawn_on "
            "FROM sis.enrollments WHERE academic_year = %s AND status = 'active'",
            (academic_year,),
        )
        cols = [
            "enrollment_id",
            "student_id",
            "school_id",
            "class_id",
            "enrolled_on",
            "withdrawn_on",
        ]
        return [dict(zip(cols, row, strict=True)) for row in cur.fetchall()]


def school_context(conn: psycopg.Connection) -> dict[int, dict]:
    """One entry per school: {"school_id", "school_profile", "intervention"}
    (see edu_datagen.profiles.build_school_ctx) -- lets `tick` continue the
    same believable attendance/assessment story (profile bias, seasonality,
    post-intervention ramp) for days it adds beyond the seeded history."""
    from edu_datagen.profiles import build_school_ctx

    with conn.cursor() as cur:
        cur.execute("SELECT school_id, school_profile FROM sis.schools")
        schools = [
            {"school_id": school_id, "school_profile": profile}
            for school_id, profile in cur.fetchall()
        ]
        cur.execute(
            "SELECT school_id, intervention_type, start_date FROM sis.interventions "
            "ORDER BY start_date ASC"
        )
        interventions = [
            {"school_id": school_id, "intervention_type": itype, "start_date": start_date}
            for school_id, itype, start_date in cur.fetchall()
        ]
    return build_school_ctx(schools, interventions)


def sample_classes(conn: psycopg.Connection, academic_year: str, limit: int = 20) -> list[dict]:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT c.class_id, c.school_id, c.grade_level, s.school_code, s.school_type "
            "FROM sis.classes c JOIN sis.schools s ON s.school_id = c.school_id "
            "WHERE c.academic_year = %s ORDER BY c.class_id LIMIT %s",
            (academic_year, limit),
        )
        cols = ["class_id", "school_id", "grade_level", "school_code", "school_type"]
        return [dict(zip(cols, row, strict=True)) for row in cur.fetchall()]


def gender_by_student(conn: psycopg.Connection) -> dict[int, str]:
    """All student_id -> gender, for the gender-aware attendance/assessment
    effects (edu_datagen.gender_effects) `tick` continues applying to new
    days/sittings beyond the seeded history."""
    with conn.cursor() as cur:
        cur.execute("SELECT student_id, gender FROM sis.students")
        return dict(cur.fetchall())


def sample_students(conn: psycopg.Connection, limit: int = 500) -> list[dict]:
    with conn.cursor() as cur:
        cur.execute(
            # Full column set: rows sampled here are re-inserted verbatim by
            # the duplicate-student defect path (tick.maybe_duplicate_student),
            # which requires every column in TABLE_COLUMNS['students'].
            "SELECT student_id, student_code, first_name, last_name, "
            "date_of_birth, gender, home_latitude, home_longitude, "
            "created_at, updated_at "
            "FROM sis.students WHERE student_code IS NOT NULL "
            "ORDER BY student_id LIMIT %s",
            (limit,),
        )
        cols = [
            "student_id",
            "student_code",
            "first_name",
            "last_name",
            "date_of_birth",
            "gender",
            "home_latitude",
            "home_longitude",
            "created_at",
            "updated_at",
        ]
        return [dict(zip(cols, row, strict=True)) for row in cur.fetchall()]


def sample_attendance(conn: psycopg.Connection, limit: int = 500) -> list[dict]:
    with conn.cursor() as cur:
        cur.execute(
            "SELECT attendance_id, student_id, class_id, school_id, attendance_date, "
            "status, recorded_at FROM sis.attendance_events "
            "ORDER BY attendance_id DESC LIMIT %s",
            (limit,),
        )
        cols = [
            "attendance_id",
            "student_id",
            "class_id",
            "school_id",
            "attendance_date",
            "status",
            "recorded_at",
        ]
        return [dict(zip(cols, row, strict=True)) for row in cur.fetchall()]


def insert_rows(conn: psycopg.Connection, table: str, rows: list[dict]) -> int:
    if not rows:
        return 0
    cols, has_identity = TABLE_COLUMNS[table]
    col_list = ", ".join(cols)
    placeholders = ", ".join(["%s"] * len(cols))
    overriding = "OVERRIDING SYSTEM VALUE " if has_identity else ""
    sql = f"INSERT INTO sis.{table} ({col_list}) {overriding}VALUES ({placeholders})"
    values = [tuple(row[c] for c in cols) for row in rows]
    with conn.cursor() as cur:
        cur.executemany(sql, values)
    return len(rows)


def update_rows(conn: psycopg.Connection, table: str, pk_col: str, rows: list[dict]) -> int:
    """Update arbitrary columns present on each row dict (besides the pk)."""
    if not rows:
        return 0
    n = 0
    with conn.cursor() as cur:
        for row in rows:
            set_cols = [c for c in row if c != pk_col]
            set_clause = ", ".join(f"{c} = %s" for c in set_cols)
            values = [row[c] for c in set_cols] + [row[pk_col]]
            cur.execute(f"UPDATE sis.{table} SET {set_clause} WHERE {pk_col} = %s", values)
            n += 1
    return n


def bump_sequence(conn: psycopg.Connection, table: str, pk: str) -> None:
    with conn.cursor() as cur:
        cur.execute(
            f"SELECT setval(pg_get_serial_sequence(%s, %s), "
            f"COALESCE((SELECT MAX({pk}) FROM sis.{table}), 1))",
            (f"sis.{table}", pk),
        )
