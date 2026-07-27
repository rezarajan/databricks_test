"""Top-level entry point tying model generation + defect injection together.

`generate_dataset` is the single function both the CLI (`seed`) and the unit
tests call: pure, deterministic, no I/O.
"""

from __future__ import annotations

from datetime import UTC, datetime

from edu_datagen.defects import inject_all_defects
from edu_datagen.model import Dataset, build_dataset


def generate_dataset(
    seed: int = 42,
    scale: float = 1.0,
    start_year: int = 2025,
) -> tuple[Dataset, dict[str, int]]:
    ds = build_dataset(seed=seed, scale=scale, start_year=start_year)
    injected_at = datetime(start_year, 12, 1, tzinfo=UTC)
    defect_counts = inject_all_defects(ds, seed=seed, scale=scale, injected_at=injected_at)
    return ds, defect_counts


__all__ = ["generate_dataset", "Dataset"]
