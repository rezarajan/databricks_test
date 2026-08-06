# RETIRED 2026-08-06 (unused-compute sweep) — the edu-sis-seed Databricks job
# + /Shared/edu/seed_sis notebook (the LAST classic job-cluster compute in
# the workspace) seeded the retired Azure Postgres `sis` database. Seeding
# now targets Lakebase over the Postgres wire protocol with NO Databricks
# compute at all: `just lakebase-seed` / `just lakebase-tick`
# (scripts/lakebase-datagen.sh). Resources destroyed by this removal; git
# history (pre-2026-08-06) has the prior contents.
