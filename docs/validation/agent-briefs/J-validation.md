# Slice J — End-to-end validation harness

Persona: `.claude/agents/data-engineer.md`. Read: `instructions.md`
(Acceptance test section), `platform/contracts/`, justfile, and the real
components as built.

## Deliverables

1. `scripts/validate.py` (uv script dir `scripts/` with pyproject pinning
   `trino`, `requests`, `psycopg[binary]`) implementing the acceptance checks,
   each returning PASS/FAIL/SKIP(reason) — machine-checked, no vibes:
   1. platform services healthy (k8s pods ready; Trino /v1/info; MinIO live;
      Lakekeeper ping; Superset /health; OM /health if deployed)
   2. source seeded (sis row counts > thresholds; dq_injected_defects nonempty)
   3. CDC works (bronze row counts ≥ source counts; envelope columns present;
      after a `tick`+`stream --once`, new rows appear with _cdc_op != 'r')
   4. raw persisted (MinIO bucket lakehouse has bronze data files)
   5. dbt built (silver+gold tables exist and nonempty; run_results success)
   6. quality checks ran and SURFACED defects (dq.check_results has warn/fail
      rows; every defect_type in sis.dq_injected_defects has ≥1 corresponding
      non-pass check or nonzero dq_source_defect_summary detected count)
   7. catalogue populated (OM API: lakehouse tables present, ≥1 table with
      owner+domain; SKIP with reason if OM not deployed)
   8. lineage exposed (OM lineage API returns upstream+downstream edges for
      gold.agg_attendance_school_daily incl. column lineage; SKIP if OM absent)
   9. governed metrics present (semantic metrics defined in dbt manifest;
      metric marts nonempty; attendance_rate values in [0,1])
   10. dashboards live (Superset API: 3 dashboards exist; chart data endpoint
       returns rows for ≥1 chart per dashboard)
   11. metric traceability (walk dbt manifest lineage from
       mart_metrics_attendance_school attendance_rate back to
       source.sis.attendance_events — assert path exists; print it)
   12. teardown/recreate documented (check runbook section exists — static)
   Output: human table + writes `docs/validation/VALIDATION.md` with timestamped
   results and evidence snippets (row counts, ids). Exit non-zero if any PASS-
   required check fails (SKIPs allowed only for OM when not deployed).
2. Wire `just validate` (already stubbed) to it; fix any justfile drift against
   real component CLIs (verify each recipe's command exists — adjust recipes or
   flag).

## Definition of done
`uv run python scripts/validate.py` executes end-to-end against the live local
stack (run it; if some phases aren't done yet, run what exists and report
which checks currently FAIL/SKIP and why). Report to
docs/validation/agent-reports/J-validation.md. Do NOT edit TASK_PROGRESS.md.
Touch only scripts/, justfile, docs/validation/VALIDATION.md, and your report.
