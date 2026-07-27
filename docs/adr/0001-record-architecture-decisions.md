# ADR-0001: Record architecture decisions

Status: Accepted (2026-07-27)

## Context

This platform makes a series of consequential, hard-to-reverse decisions:
IaC tool choice, the durable storage/table-format boundary, the local parity
stack, the CDC implementation, transformation/metrics ownership, catalogue
choice, reporting deployment target, orchestration posture, and the data
quality architecture. These decisions are made once by the orchestrating
session and then executed by multiple parallel agents (see
`TASK_PROGRESS.md`, Phase 1 slices A–F) who need a single, stable place to
find *why* a decision was made, not just what was built — especially since
work may pause and resume across sessions.

Without a durable record, later contributors (human or agent) risk
re-litigating settled trade-offs, silently drifting from the contracts in
`platform/contracts/`, or reintroducing rejected alternatives (e.g.
Terraform, Airbyte, Dagster) without re-evaluating why they were rejected.

## Decision

Record every consequential architecture decision as a numbered
Architecture Decision Record (ADR) under `docs/adr/`, using the format:

```
# ADR-NNNN: <title>

Status: Proposed | Accepted | Superseded by ADR-XXXX (date)

## Context
## Decision
## Consequences
```

Rules:

* One decision per ADR; numbers are sequential and never reused.
* Every ADR states rejected alternatives explicitly, not just the chosen
  option.
* ADRs are immutable once accepted — a changed decision gets a new ADR that
  supersedes the old one (mark the old one's Status accordingly); do not
  edit history in place.
* `TASK_PROGRESS.md`'s "Key decisions" section is a summary index; this
  directory is the source of truth for rationale.

## Consequences

* Positive: decisions survive session boundaries and agent handoffs;
  onboarding a new contributor (or agent) means reading `docs/adr/` rather
  than reverse-engineering intent from code.
* Positive: rejected alternatives are visible, reducing repeated debate.
* Cost: discipline overhead — every non-trivial choice needs a short
  written record; skipped for reversible, low-stakes implementation detail
  (those belong in code comments or component READMEs, not ADRs).
