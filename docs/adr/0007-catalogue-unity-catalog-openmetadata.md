# ADR-0007: Unity Catalog on Azure / OpenMetadata locally for catalogue and lineage

Status: Accepted (2026-07-27)

## Context

`instructions.md` treats catalogue functionality as mandatory from the
first data asset, not a later enhancement, requiring: source-system
registration, table/column registration, descriptions, ownership,
domains/logical grouping, classifications/tags, data-quality state,
upstream/downstream and column-level lineage, transformation context, and
downstream reporting-asset visibility. It also states the target Azure
implementation "should use Unity Catalog where it provides these
capabilities," while the local implementation must "prove the same
operational governance workflow using an appropriate open-source
catalogue" without emulating Databricks.

Unity Catalog is mandated as the Azure governance system regardless (it
also gates data access via grants — a requirement independent of
cataloguing), so the real decision is which catalogue proves the same
workflow locally, since Unity Catalog itself is not deployable outside
Databricks.

## Decision

* **Azure**: Unity Catalog is the catalogue and lineage system —
  metastore, catalog/schema/table registration, ownership grants,
  classifications, and lineage (captured automatically from Databricks
  SQL/notebook/job execution plus ingested from dbt artifacts) all live in
  UC. This is not an additional integration to build; it is inherent to
  using Databricks as mandated.
* **Local**: OpenMetadata (with an OpenSearch backing index) proves the
  identical workflow — source-system registration (the `sis` Postgres
  connection), table/column registration and descriptions (ingested from
  Trino's `lakehouse` catalog), ownership and domain tags (bootstrapped per
  `platform/contracts/platform-contract.md`'s domain conventions:
  `education`, `platform-quality`), lineage (ingested from dbt's
  `manifest.json`/`catalog.json` via OpenMetadata's dbt ingestion recipe,
  plus Trino query lineage and a Superset ingestion recipe for dashboard
  registration), and data-quality state (surfaced from the `dq.*` tables
  the quality loader populates).
* Both catalogues consume the same upstream artifact: dbt's compiled
  manifest/catalog JSON describing models, columns, tests, and the
  ref()/source() dependency graph. Neither catalogue is hand-fed
  descriptions independently of dbt's `description:` fields — dbt YAML is
  the authored source, catalogue ingestion is a sync, not a second
  authoring surface.

Rejected alternatives:

* **DataHub** — a capable open-source alternative with strong lineage
  visualization, but a heavier deployment (its own Kafka + Elasticsearch +
  GMS + frontend topology) than OpenMetadata's Postgres + OpenSearch
  footprint, which matters under the ~8 GiB local budget (ADR-0004).
* **Apache Atlas** — mature in the Hadoop/Hive ecosystem, weaker
  out-of-the-box dbt/Trino/Superset ingestion connectors than
  OpenMetadata's actively maintained recipes for exactly this stack.
* **No local catalogue (rely on dbt docs alone)** — `dbt docs generate`
  gives a lineage graph and column docs, but no ownership/domain/tag
  model, no operational data-quality-state surface, and no
  source-system/BI registration — insufficient against the explicit
  catalogue requirement list in `instructions.md`. Rejected; dbt docs
  remain a useful secondary/offline view, not a substitute for the
  catalogue.
* **Skip cataloguing locally, treat it as Azure-only** — `instructions.md`
  is explicit that catalogue functionality is mandatory "from the first
  data asset," and the local stack must "validate the portable contracts
  and boundaries," which includes the catalogue workflow; rejected.

## Consequences

* Local and Azure governance both derive from the same dbt artifacts,
  which keeps the two catalogues from diverging in what they claim about
  ownership/lineage — the risk of drift is concentrated in "did someone
  update the dbt YAML," not "which catalogue has stale metadata."
* OpenMetadata + OpenSearch is still the heaviest local component pair
  (documented in ADR-0004 as its own `profiles/catalog` overlay for RAM
  reasons); catalogue validation is consequently the one workflow that may
  need to be run in a separate pass from the core data path on this host.
* Migrating from OpenMetadata to Unity Catalog is a re-ingestion (point
  Unity Catalog's dbt/Databricks-native lineage capture at the same dbt
  project), not a data migration — no catalogue-specific metadata needs to
  be carried over by hand.
