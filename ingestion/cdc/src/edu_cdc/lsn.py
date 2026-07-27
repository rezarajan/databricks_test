"""Postgres LSN (log sequence number) text <-> int conversion.

`pg_lsn` values are rendered as `<hi>/<lo>` hex pairs (e.g. "0/1630CD8").
The CDC envelope's `_cdc_lsn` column stores a single monotonic bigint, so we
convert to/from that representation here.
"""

from __future__ import annotations


def lsn_str_to_int(lsn: str) -> int:
    """Convert a Postgres `pg_lsn` text representation to an integer."""
    hi, lo = lsn.strip().split("/")
    return (int(hi, 16) << 32) | int(lo, 16)


def lsn_int_to_str(lsn: int) -> str:
    """Convert an integer LSN back to Postgres `pg_lsn` text representation."""
    return f"{(lsn >> 32):X}/{(lsn & 0xFFFFFFFF):X}"
