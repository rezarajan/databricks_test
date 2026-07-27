"""Deterministic surrogate-id allocation.

All target tables use `BIGINT GENERATED ALWAYS AS IDENTITY` primary keys.
To keep generation fully deterministic and DB-independent (testable without
Postgres), edu_datagen assigns ids itself in pure Python and inserts them
explicitly with `OVERRIDING SYSTEM VALUE`; the identity sequence is then
fast-forwarded (see db.py) so later `tick` inserts continue cleanly.
"""

from __future__ import annotations


class IdAllocator:
    """Per-table monotonically increasing id counter, starting at 1."""

    def __init__(self, start: dict[str, int] | None = None) -> None:
        self._next: dict[str, int] = dict(start or {})

    def next(self, table: str) -> int:
        current = self._next.get(table, 1)
        self._next[table] = current + 1
        return current

    def peek(self, table: str) -> int:
        """Next id that would be allocated, without consuming it."""
        return self._next.get(table, 1)

    def fast_forward(self, table: str, at_least: int) -> None:
        """Ensure the next id for `table` is >= at_least (used by tick)."""
        current = self._next.get(table, 1)
        if at_least > current:
            self._next[table] = at_least
