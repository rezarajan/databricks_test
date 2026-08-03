# Baked-in Superset config for the container image. Reads DB/Redis/secret from
# environment variables so the SAME image runs locally and on Azure. The local
# k8s stack mounts its own ConfigMap over this file (subPath), so this is the
# config used on Azure Container Apps (which has no ConfigMap mount).
#
# Azure specifics handled here that the local mount doesn't need:
#   - URL-encode the generated DB/Redis passwords (they contain URL-unsafe chars)
#   - Postgres sslmode=require (Azure Database for PostgreSQL mandates TLS)
#   - Redis over TLS (rediss://) with an access key, when provided
import os
from urllib.parse import quote_plus

# --- Metadata database (Postgres) ---
DATABASE_DIALECT = os.environ.get("DATABASE_DIALECT", "postgresql")
DATABASE_USER = os.environ.get("DATABASE_USER", "superset")
DATABASE_PASSWORD = os.environ.get("DATABASE_PASSWORD", "")
DATABASE_HOST = os.environ.get("DATABASE_HOST", "localhost")
DATABASE_PORT = os.environ.get("DATABASE_PORT", "5432")
DATABASE_DB = os.environ.get("DATABASE_DB", "superset")
DATABASE_SSLMODE = os.environ.get("DATABASE_SSLMODE", "require")

SQLALCHEMY_DATABASE_URI = (
    f"{DATABASE_DIALECT}://{DATABASE_USER}:{quote_plus(DATABASE_PASSWORD)}"
    f"@{DATABASE_HOST}:{DATABASE_PORT}/{DATABASE_DB}?sslmode={DATABASE_SSLMODE}"
)

SECRET_KEY = os.environ["SUPERSET_SECRET_KEY"]

# --- Cache: Redis when host+password provided (Azure Cache for Redis, TLS),
#     otherwise in-memory SimpleCache. ---
REDIS_HOST = os.environ.get("REDIS_HOST", "")
REDIS_PORT = os.environ.get("REDIS_PORT", "6380")
REDIS_PASSWORD = os.environ.get("REDIS_PASSWORD", "")
REDIS_SSL = os.environ.get("REDIS_SSL", "true").lower() == "true"

if REDIS_HOST and REDIS_PASSWORD:
    _scheme = "rediss" if REDIS_SSL else "redis"
    _redis_url = f"{_scheme}://:{quote_plus(REDIS_PASSWORD)}@{REDIS_HOST}:{REDIS_PORT}/1"
    CACHE_CONFIG = {
        "CACHE_TYPE": "RedisCache",
        "CACHE_DEFAULT_TIMEOUT": 300,
        "CACHE_KEY_PREFIX": "superset_cache_",
        "CACHE_REDIS_URL": _redis_url,
    }
else:
    # No Redis credentials wired yet — in-memory cache keeps the app functional.
    CACHE_CONFIG = {"CACHE_TYPE": "SimpleCache", "CACHE_DEFAULT_TIMEOUT": 300}
DATA_CACHE_CONFIG = CACHE_CONFIG

FEATURE_FLAGS = {"GLOBAL_ASYNC_QUERIES": False}

# --- Databricks SQL warehouse connection password (Azure only) ---
# AAD tokens expire hourly, unsuitable for a persistent Superset DB
# connection, so the Databricks database asset
# (reporting/superset/assets/databases/lakehouse.databricks.yaml) commits a
# non-secret placeholder password (Superset's masked-password convention,
# XXXXXXXXXX) in its sqlalchemy_uri. This hook substitutes the real token --
# read from DATABRICKS_TOKEN, wired as a Key Vault-backed secret env var on
# the Container App -- for every connection Superset opens to a `databricks`
# drivername. Non-Databricks connections (Trino, the Superset metadata
# Postgres) fall through to url.password unchanged, so local kind and the
# existing Trino asset are unaffected.
#
# PRODUCTION NOTE: this PAT is a demo shortcut tied to a human AAD identity
# (90-day lifetime). Production should mint credentials via Databricks OAuth
# M2M (client-credentials grant) using the runner service principal instead
# of a long-lived personal access token.
def _custom_password_store(url):
    if url.drivername == "databricks":
        return os.environ.get("DATABRICKS_TOKEN", url.password)
    return url.password


SQLALCHEMY_CUSTOM_PASSWORD_STORE = _custom_password_store

# --- Branding / theme polish (Stream F, reporting/superset assets-as-code) ---
# Cosmetic only -- does not touch any dashboard/chart data or logic. This file
# is baked into the container image (see ./Dockerfile), so a change here does
# NOT take effect by re-running import_assets.py (that only pushes assets/
# YAML via the REST API, never server config); it requires an operator to
# rebuild + push the image and restart the Azure Container App revision. See
# reporting/superset/README.md's "Theme" section for the exact command.
APP_NAME = "Edu Insights"
LOGO_TOOLTIP = "Education Data Platform -- governed gold-layer analytics"
LOGO_RIGHT_TEXT = "Gold Layer Analytics"

# THEME_OVERRIDES schema per Superset 4.1.2's superset/config.py (confirmed
# live against the pinned apache/superset:4.1.2 source, not guessed): a plain
# dict merged into the Ant Design theme -- {"borderRadius": int, "colors":
# {"primary"|"secondary"|"grayscale": {"base": "<css color>"}}}.
THEME_OVERRIDES: dict = {
    "borderRadius": 6,
    "colors": {
        "primary": {"base": "#2563EB"},  # indigo/blue -- primary actions, links
        "secondary": {"base": "#0D9488"},  # teal -- secondary accents
        "grayscale": {"base": "#475569"},  # slate -- neutral text/borders
    },
}
