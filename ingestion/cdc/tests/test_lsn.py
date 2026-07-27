from __future__ import annotations

import pytest

from edu_cdc.lsn import lsn_int_to_str, lsn_str_to_int


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("0/0", 0),
        ("0/1630CD8", 0x1630CD8),
        ("16/B374D848", (0x16 << 32) | 0xB374D848),
    ],
)
def test_lsn_str_to_int(text, expected):
    assert lsn_str_to_int(text) == expected


@pytest.mark.parametrize("value", [0, 0x1630CD8, (0x16 << 32) | 0xB374D848, 123456789])
def test_lsn_roundtrip(value):
    assert lsn_str_to_int(lsn_int_to_str(value)) == value


def test_lsn_int_to_str_format():
    assert lsn_int_to_str(0x1630CD8) == "0/1630CD8"
