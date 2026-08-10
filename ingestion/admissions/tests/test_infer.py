"""Schema-inference unit tests. Inline fixtures only — never real priv/ data."""

from pathlib import Path

from adm_loader.infer import infer_table_schema


def write(tmp_path: Path, text: str) -> Path:
    p = tmp_path / "fixture.csv"
    p.write_text(text)
    return p


def types(schema) -> dict[str, str]:
    return dict(schema.columns)


def test_int_column_maps_to_bigint(tmp_path):
    schema = infer_table_schema(write(tmp_path, "a\n1\n2\n3\n"))
    assert types(schema) == {"a": "bigint"}
    assert schema.row_count == 3


def test_float_and_int_with_nulls_map_to_double(tmp_path):
    schema = infer_table_schema(write(tmp_path, "a,b\n1.5,1\n2.0,\n"))
    assert types(schema) == {"a": "double precision", "b": "double precision"}


def test_all_null_column_falls_back_to_text(tmp_path):
    # pandas infers float64 for all-NULL; the landing zone needs text so
    # future dumps with real string values still load.
    schema = infer_table_schema(write(tmp_path, "a,b\n,x\n,y\n"))
    assert types(schema)["a"] == "text"
    assert types(schema)["b"] == "text"


def test_bool_column_maps_to_boolean(tmp_path):
    schema = infer_table_schema(write(tmp_path, "a\nTrue\nFalse\n"))
    assert types(schema) == {"a": "boolean"}


def test_timestamp_and_date_detection(tmp_path):
    csv = (
        "ts,d,s\n2026-08-06 14:17:00.123,2020-01-31,hello\n"
        "2026-08-06 14:18:00.456,2021-12-01,world\n"
    )
    schema = infer_table_schema(write(tmp_path, csv))
    assert types(schema) == {"ts": "timestamp", "d": "date", "s": "text"}


def test_uuid_like_stays_text(tmp_path):
    csv = "id\n0b96f8f2-1111-2222-3333-444455556666\n0b96f8f2-aaaa-bbbb-cccc-ddddeeeeffff\n"
    schema = infer_table_schema(write(tmp_path, csv))
    assert types(schema) == {"id": "text"}


def test_ddl_marks_primary_key_not_null(tmp_path):
    schema = infer_table_schema(write(tmp_path, "id,v\nx,1\ny,2\n"))
    ddl = schema.ddl("admissions", "t", "id")
    assert '"id" text not null' in ddl
    assert 'create table if not exists "admissions"."t"' in ddl
