# Education data platform — command surface.
# Thin wrappers only: business logic lives in dbt / python components.

set dotenv-load := true

kube_context := "kind-edu-platform"

default:
    @just --list

# ── Bootstrap ────────────────────────────────────────────────────────────────

# Verify (and where possible install) local prerequisites
bootstrap:
    ./scripts/bootstrap.sh

# ── Local platform lifecycle ─────────────────────────────────────────────────

# Create kind cluster and deploy all platform services
local-up:
    ./scripts/local-up.sh

# Tear down the local platform (deletes the kind cluster)
local-down:
    kind delete cluster --name edu-platform

# Show service endpoints and start port-forwards
endpoints:
    ./scripts/endpoints.sh

# ── Data lifecycle ───────────────────────────────────────────────────────────

# Create + seed the operational SIS source database (deterministic)
seed *ARGS:
    cd datagen && uv run edu-datagen seed {{ARGS}}

# Advance the source database one day (new + late + changed records) for CDC demos
tick *ARGS:
    cd datagen && uv run edu-datagen tick {{ARGS}}

# Run CDC: initial snapshot then consume outstanding WAL changes into bronze
ingest:
    cd ingestion/cdc && uv run edu-cdc snapshot && uv run edu-cdc stream --once

# Seed the LAKEBASE SIS source (Azure demo path — mints a 1h OAuth DB
# credential; ingestion then happens automatically via Lakebase CDF)
lakebase-seed *ARGS:
    ./scripts/lakebase-datagen.sh seed {{ARGS}}

# Advance the Lakebase source one day (CDF picks changes up within ~15s)
lakebase-tick *ARGS:
    ./scripts/lakebase-datagen.sh tick {{ARGS}}

# Replicate the admissions CSV exports (priv/) into the Lakebase landing
# zone `admissions` schema (pandas-inferred DDL; CDF replicates to bronze_adm)
admissions-load *ARGS:
    ./scripts/lakebase-admissions-load.sh {{ARGS}}

# PROOF: a "new job forgot to strip PII" simulation — builds a gold model
# selecting a PII column; the on-run-end PII guard must FAIL the build.
pii-leak-demo:
    cd transform/dbt && uv run dbt build --select mart_pii_leak_demo \
        --vars '{enable_pii_leak_demo: true}' --target databricks

# Build all dbt models (silver + gold + metric marts)
dbt-build *ARGS:
    cd transform/dbt && uv run dbt build {{ARGS}}

# Run dbt tests only
test *ARGS:
    cd transform/dbt && uv run dbt test {{ARGS}}

# Persist dbt run/test results into the dq schema for dashboards + catalogue
quality:
    cd quality && uv run edu-quality load

# Import Superset database connection, datasets, and dashboards
superset-init:
    cd reporting/superset && uv run python import_assets.py

# Sync assets, descriptions, ownership, lineage, and DQ state to OpenMetadata
catalog-sync:
    cd catalog && ./sync.sh

# ── Validation ───────────────────────────────────────────────────────────────

# End-to-end acceptance checks; writes evidence to docs/validation/
validate:
    uv run --project scripts python scripts/validate.py

# ── Azure (OpenTofu) ─────────────────────────────────────────────────────────

azure-plan env="dev":
    cd infra/azure/envs/{{env}} && tofu init && tofu plan

azure-apply env="dev":
    cd infra/azure/envs/{{env}} && tofu init && tofu apply

azure-destroy env="dev":
    cd infra/azure/envs/{{env}} && tofu destroy

# Validate all OpenTofu modules and envs without cloud credentials
azure-validate:
    ./scripts/tofu-validate.sh
