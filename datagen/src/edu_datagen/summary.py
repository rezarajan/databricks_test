"""`summary`: row counts per table + defect counts, human-readable."""

from __future__ import annotations

from edu_datagen.model import TABLE_ORDER


def format_summary(row_counts: dict[str, int], defect_counts: dict[str, int]) -> str:
    """Pure formatting, testable without Postgres."""
    lines = ["Row counts:"]
    for table in TABLE_ORDER:
        lines.append(f"  {table:<24} {row_counts.get(table, 0):>8,}")

    lines.append("")
    lines.append("Injected defects (sis.dq_injected_defects, by defect_type):")
    if defect_counts:
        total = 0
        for defect_type, n in sorted(defect_counts.items()):
            lines.append(f"  {defect_type:<28} {n:>8,}")
            total += n
        lines.append(f"  {'TOTAL':<28} {total:>8,}")
    else:
        lines.append("  (none)")

    return "\n".join(lines)
