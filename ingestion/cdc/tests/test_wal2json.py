from __future__ import annotations

from datetime import UTC, date, datetime
from decimal import Decimal

from edu_cdc.wal2json import parse_wal2json_message, to_envelope_row

STUDENTS_COLUMNS = [
    "student_id",
    "student_code",
    "first_name",
    "last_name",
    "date_of_birth",
    "gender",
    "created_at",
    "updated_at",
]

ASSESSMENT_RESULTS_COLUMNS = [
    "result_id",
    "assessment_id",
    "student_id",
    "school_id",
    "score",
    "result_date",
    "created_at",
    "updated_at",
]

EXTRACTED_AT = datetime(2026, 7, 27, 11, 0, 0, tzinfo=UTC)


def test_parse_insert_message(load_fixture):
    event = parse_wal2json_message(load_fixture("insert_students.json"))
    assert event is not None
    assert event.action == "I"
    assert event.cdc_op == "c"
    assert event.schema == "sis"
    assert event.table == "students"
    assert event.columns["student_id"] == 42
    assert event.columns["date_of_birth"] == date(2012, 5, 14)
    assert event.columns["created_at"] == datetime(
        2026, 7, 27, 10, 0, 0, 123456, tzinfo=UTC
    )
    assert event.identity == {}


def test_insert_to_envelope_row(load_fixture):
    event = parse_wal2json_message(load_fixture("insert_students.json"))
    row = to_envelope_row(
        event, STUDENTS_COLUMNS, lsn=1000, extracted_at=EXTRACTED_AT, source_table="sis.students"
    )
    assert row["student_id"] == 42
    assert row["student_code"] == "S-0042"
    assert row["first_name"] == "Amina"
    assert row["_cdc_op"] == "c"
    assert row["_cdc_lsn"] == 1000
    assert row["_cdc_extracted_at"] == EXTRACTED_AT
    assert row["_cdc_source_table"] == "sis.students"
    # every source column must be present (full row fidelity)
    assert set(STUDENTS_COLUMNS) <= set(row.keys())


def test_parse_update_message(load_fixture):
    event = parse_wal2json_message(load_fixture("update_students.json"))
    assert event.action == "U"
    assert event.cdc_op == "u"
    assert event.columns["student_code"] == "S-0042-A"
    assert event.identity == {"student_id": 42}


def test_update_to_envelope_row_uses_new_values(load_fixture):
    event = parse_wal2json_message(load_fixture("update_students.json"))
    row = to_envelope_row(
        event, STUDENTS_COLUMNS, lsn=2000, extracted_at=EXTRACTED_AT, source_table="sis.students"
    )
    assert row["student_code"] == "S-0042-A"
    assert row["_cdc_op"] == "u"
    assert row["_cdc_lsn"] == 2000


def test_parse_delete_message(load_fixture):
    event = parse_wal2json_message(load_fixture("delete_students.json"))
    assert event.action == "D"
    assert event.cdc_op == "d"
    assert event.columns == {}
    assert event.identity == {"student_id": 42}


def test_delete_to_envelope_row_fills_non_key_columns_with_null(load_fixture):
    event = parse_wal2json_message(load_fixture("delete_students.json"))
    row = to_envelope_row(
        event, STUDENTS_COLUMNS, lsn=3000, extracted_at=EXTRACTED_AT, source_table="sis.students"
    )
    # PK carried via `identity`.
    assert row["student_id"] == 42
    # Every other source column filled with NULL, per REPLICA IDENTITY DEFAULT.
    for col in ("student_code", "first_name", "last_name", "date_of_birth", "gender"):
        assert row[col] is None
    assert row["_cdc_op"] == "d"
    assert row["_cdc_source_table"] == "sis.students"


def test_numeric_column_coerced_to_decimal(load_fixture):
    event = parse_wal2json_message(load_fixture("update_assessment_results_numeric.json"))
    row = to_envelope_row(
        event,
        ASSESSMENT_RESULTS_COLUMNS,
        lsn=4000,
        extracted_at=EXTRACTED_AT,
        source_table="sis.assessment_results",
    )
    assert row["score"] == Decimal("88.50")
    assert row["result_date"] == date(2026, 6, 1)


def test_numeric_column_as_native_json_number_is_coerced_to_decimal(load_fixture):
    # Captured verbatim from a live wal2json 2.x stream: `numeric` columns
    # are sometimes sent as bare JSON numbers, not quoted strings.
    event = parse_wal2json_message(load_fixture("insert_assessment_results_native_numeric.json"))
    row = to_envelope_row(
        event,
        ASSESSMENT_RESULTS_COLUMNS,
        lsn=5000,
        extracted_at=EXTRACTED_AT,
        source_table="sis.assessment_results",
    )
    assert row["score"] == Decimal("88.5")


def test_begin_and_commit_messages_are_ignored(load_fixture):
    assert parse_wal2json_message(load_fixture("begin.json")) is None
    assert parse_wal2json_message(load_fixture("commit.json")) is None
