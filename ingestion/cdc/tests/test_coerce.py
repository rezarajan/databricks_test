from __future__ import annotations

from datetime import UTC, date, datetime
from decimal import Decimal

import pytest

from edu_cdc.coerce import coerce_wal2json_value
from edu_cdc.typemap import parse_wal2json_column_type


def _t(pg_type: str):
    return parse_wal2json_column_type(pg_type)


def test_coerce_none_passes_through():
    assert coerce_wal2json_value(None, _t("text")) is None
    assert coerce_wal2json_value(None, _t("numeric(6,2)")) is None


def test_coerce_date():
    assert coerce_wal2json_value("2012-05-14", _t("date")) == date(2012, 5, 14)


def test_coerce_timestamptz_with_short_offset():
    result = coerce_wal2json_value("2026-07-27 10:00:00.123456+00", _t("timestamp with time zone"))
    assert result == datetime(2026, 7, 27, 10, 0, 0, 123456, tzinfo=UTC)


def test_coerce_timestamptz_without_fraction():
    result = coerce_wal2json_value("2026-07-27 10:05:00+00", _t("timestamp with time zone"))
    assert result == datetime(2026, 7, 27, 10, 5, 0, tzinfo=UTC)


def test_coerce_numeric_string():
    assert coerce_wal2json_value("88.50", _t("numeric(6,2)")) == Decimal("88.50")


def test_coerce_numeric_native_json_number():
    # wal2json 2.x observed emitting `numeric` as an unquoted JSON number.
    assert coerce_wal2json_value(88.5, _t("numeric(6,2)")) == Decimal("88.5")


def test_coerce_bigint():
    assert coerce_wal2json_value(42, _t("bigint")) == 42
    assert coerce_wal2json_value("42", _t("bigint")) == 42


def test_coerce_boolean_variants():
    assert coerce_wal2json_value(True, _t("boolean")) is True
    assert coerce_wal2json_value("t", _t("boolean")) is True
    assert coerce_wal2json_value("f", _t("boolean")) is False


def test_coerce_text_passthrough():
    assert coerce_wal2json_value("hello", _t("text")) == "hello"


def test_coerce_boolean_invalid_raises():
    with pytest.raises(ValueError):
        coerce_wal2json_value("maybe", _t("boolean"))
