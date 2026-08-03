# Copy to dev.tfvars (gitignored — only *.example.tfvars is tracked) and fill
# in the values that have no safe default. Apply with:
#   tofu apply -var-file=dev.tfvars

project     = "edu"
environment = "dev"
location    = "eastus2"

# Required before `tofu apply` (left blank so `tofu validate` never needs
# real credentials):
azure_subscription_id = "00000000-0000-0000-0000-000000000000"
databricks_account_id = "00000000-0000-0000-0000-000000000000"

# Grant yourself Key Vault Administrator so you can read/write secrets
# out-of-band during bootstrap:
key_vault_administrator_object_ids = [
  "00000000-0000-0000-0000-000000000000",
]

# Unity Catalog: most orgs have exactly one metastore per Azure region. Set
# uc_create_metastore = false and provide uc_existing_metastore_id if one
# already exists for `location`.
uc_create_metastore = true

# Cost-sensitive dev sizing (already the module defaults — listed here for
# visibility; raise for a production environment):
postgres_sku_name           = "B_Standard_B1ms"
redis_sku_name              = "Basic"
redis_capacity              = 0
databricks_sql_cluster_size = "2X-Small"
storage_replication_type    = "LRS"
superset_min_replicas       = 1
superset_max_replicas       = 2
dashapp_min_replicas        = 0
dashapp_max_replicas        = 2
