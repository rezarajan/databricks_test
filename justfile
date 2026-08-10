# Education data platform — command surface.
# Thin wrappers only: business logic lives in dbt / python components.

set dotenv-load := true

default:
    @just --list

# ── Bootstrap ────────────────────────────────────────────────────────────────

# Verify local prerequisites (uv, just, tofu, az, jj)
bootstrap:
    ./scripts/bootstrap.sh

# ── Data lifecycle (Lakebase Postgres is the canonical source) ───────────────

# Seed the LAKEBASE SIS source (mints a 1h OAuth DB credential; ingestion
# then happens automatically via Lakebase CDF)
lakebase-seed *ARGS:
    ./scripts/lakebase-datagen.sh seed {{ARGS}}

# Advance the Lakebase source one day (CDF picks changes up within ~15s)
lakebase-tick *ARGS:
    ./scripts/lakebase-datagen.sh tick {{ARGS}}

# Replicate the admissions CSV exports (priv/) into the Lakebase landing
# zone `admissions` schema (pandas-inferred DDL; CDF replicates to bronze_adm)
admissions-load *ARGS:
    ./scripts/lakebase-admissions-load.sh {{ARGS}}

# Local dbt engine is dbt Fusion (`dbt` on PATH, v2 — verified compatible:
# full build, on-run-end PII guard, quarantine, artifacts). The uv env in
# transform/dbt stays pinned to dbt-core/dbt-databricks 1.10.x mirroring
# the scheduled Databricks job's engine; use `uv run dbt ...` there to
# reproduce the job exactly.

# PROOF: a "new job forgot to strip PII" simulation — builds a gold model
# selecting a PII column; the on-run-end PII guard must FAIL the build.
pii-leak-demo:
    cd transform/dbt && dbt build --select mart_pii_leak_demo \
        --vars '{enable_pii_leak_demo: true}' --target databricks

# Build all dbt models (silver + gold + metric marts)
dbt-build *ARGS:
    cd transform/dbt && dbt build {{ARGS}}

# Run dbt tests only
test *ARGS:
    cd transform/dbt && dbt test {{ARGS}}

# Persist dbt run/test results into the dq schema for dashboards + catalogue
quality:
    cd quality && uv run edu-quality load

# ── Azure (OpenTofu) ─────────────────────────────────────────────────────────

# NB: {{env}}.tfvars (gitignored; see {{env}}.example.tfvars) is passed
# explicitly — tofu does not auto-load it, and without it list-typed vars
# fall back to empty defaults and orphan the imports.tf blocks.
azure-plan env="dev" *ARGS:
    cd infra/azure/envs/{{env}} && tofu init && tofu plan -var-file={{env}}.tfvars {{ARGS}}

azure-apply env="dev" *ARGS:
    cd infra/azure/envs/{{env}} && tofu init && tofu apply -var-file={{env}}.tfvars {{ARGS}}

azure-destroy env="dev" *ARGS:
    cd infra/azure/envs/{{env}} && tofu destroy -var-file={{env}}.tfvars {{ARGS}}

# Validate all OpenTofu modules and envs without cloud credentials
azure-validate:
    ./scripts/tofu-validate.sh
