"""Statement splitting for platform/contracts/source-schema.sql must not be
confused by a literal ';' inside a `--` comment (real bug found while
smoke-testing `seed` against Postgres: the students.student_code comment
contains "natural key; NULLABLE..."). Pure string logic, no DB needed."""

from __future__ import annotations

from edu_datagen.db import SOURCE_SCHEMA_PATH, _split_statements


def test_split_ignores_semicolon_inside_comment():
    sql = """
    CREATE TABLE sis.students (
        student_id BIGINT PRIMARY KEY,
        student_code TEXT -- natural key; NULLABLE on purpose
    );
    CREATE TABLE sis.other (
        id BIGINT PRIMARY KEY
    );
    """
    statements = _split_statements(sql)
    assert len(statements) == 2
    assert "CREATE TABLE sis.students" in statements[0]
    assert "student_code TEXT" in statements[0]
    assert "CREATE TABLE sis.other" in statements[1]


def test_split_real_contract_file_has_11_create_table_statements():
    ddl_text = SOURCE_SCHEMA_PATH.read_text()
    statements = _split_statements(ddl_text)
    create_table_statements = [s for s in statements if "CREATE TABLE" in s.upper()]
    # 9 core sis.* tables + sis.interventions (intervention-impact showcase)
    # + sis.dq_injected_defects (ground-truth defect log).
    assert len(create_table_statements) == 11
    # every statement must be syntactically "complete enough" to not end
    # mid-comment/mid-column-list (regression guard for the semicolon bug).
    for s in create_table_statements:
        assert s.rstrip().endswith(")")
