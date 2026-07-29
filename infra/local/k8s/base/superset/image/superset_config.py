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
