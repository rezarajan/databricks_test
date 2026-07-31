"""edu_lakehouse — one-liner Databricks SQL access for Briefer Python blocks.

Briefer (github.com/briefercloud/briefer, AGPLv3) has **no native Databricks /
Unity Catalog data-source connector** — its built-in "Data sources" panel only
supports PostgreSQL, MySQL, BigQuery, Redshift, Athena, and DuckDB-over-files
(verified against the upstream README, 2026-07-31). This module is the
work-around: it is baked into the `ca-edu-dev-eus-01-briefer-jupyter`
Container App's image (see `infra/azure/modules/briefer-runtime/jupyter/`) so
every Python block in every Briefer notebook, Notion-style report, dashboard,
or data-app can do:

    from edu_lakehouse import gold, dq, sql

    df = gold("mart_metrics_overall")
    df = dq("check_results", limit=200)
    df = sql(
        "SELECT district_name, attendance_rate FROM lakehouse.gold.mart_metrics_attendance_district d "
        "JOIN lakehouse.gold.dim_district USING (district_id) WHERE academic_year = :year",
        year="2025-2026",
    )

Connection parameters come from environment variables Terraform wires as
Container App env/secrets on the jupyter runtime (see
`infra/azure/modules/briefer-runtime/variables.tf`):

  DATABRICKS_SERVER_HOSTNAME   e.g. adb-7405615494492878.18.azuredatabricks.net
  DATABRICKS_HTTP_PATH         e.g. /sql/1.0/warehouses/e62e2fe023b9a49b
  DATABRICKS_CATALOG           default "lakehouse"
  DATABRICKS_TOKEN             Key-Vault-backed Container App secret (DEMO: a
                                Databricks PAT). PRODUCTION: swap for OAuth
                                M2M (client-credentials) against the runner
                                service principal (appId
                                333ec9ea-6c95-49e0-ad0e-336ba0f89819) — set
                                DATABRICKS_CLIENT_ID/DATABRICKS_CLIENT_SECRET
                                instead of DATABRICKS_TOKEN; `_connect_kwargs`
                                below already branches on which is present, no
                                notebook code changes needed.

Live-verified (2026-07-31, read-only) against the real serverless warehouse
using an AAD user access token in place of a PAT (`databricks-sql-connector`
accepts any bearer token as `access_token`, not just PATs) — see
`docs/validation/briefer-databricks-connectivity.md`.
"""

from __future__ import annotations

import os
from collections.abc import Iterator
from contextlib import contextmanager
from typing import Any

import pandas as pd
from databricks import sql as dbsql

CATALOG = os.environ.get("DATABRICKS_CATALOG", "lakehouse")


def _connect_kwargs() -> dict[str, Any]:
    host = os.environ["DATABRICKS_SERVER_HOSTNAME"]
    http_path = os.environ["DATABRICKS_HTTP_PATH"]

    client_id = os.environ.get("DATABRICKS_CLIENT_ID")
    client_secret = os.environ.get("DATABRICKS_CLIENT_SECRET")
    if client_id and client_secret:
        # PRODUCTION path: OAuth M2M (client-credentials grant) against a
        # Databricks service principal. No PAT ever created or stored.
        return {
            "server_hostname": host,
            "http_path": http_path,
            "auth_type": "databricks-oauth",
            "oauth_client_id": client_id,
            "oauth_client_secret": client_secret,
        }

    token = os.environ.get("DATABRICKS_TOKEN")
    if not token:
        raise RuntimeError(
            "Neither DATABRICKS_TOKEN nor DATABRICKS_CLIENT_ID/SECRET is set. "
            "In Briefer this is normally injected as a Container App secret "
            "on the jupyter runtime (see infra/azure/modules/briefer-runtime); "
            "for local testing export DATABRICKS_TOKEN (a PAT) or, for a "
            "quick read-only check, an AAD access token: "
            "`az account get-access-token --resource "
            "2ff814a6-3304-4ab8-85cb-cd0e6f879c1d --query accessToken -o tsv`."
        )
    return {"server_hostname": host, "http_path": http_path, "access_token": token}


@contextmanager
def connection() -> Iterator[Any]:
    conn = dbsql.connect(**_connect_kwargs())
    try:
        yield conn
    finally:
        conn.close()


def sql(query: str, **params: Any) -> pd.DataFrame:
    """Run a SQL statement against the serverless warehouse, return a
    pandas DataFrame. `params` are bound as named parameters (`:name` in the
    query text) via the connector's native parameterization — never
    string-format untrusted input into `query` directly.

    Deliberately does NOT use `fetchall_arrow()` — pyarrow is not installed by
    default since databricks-sql-connector 4.0 (confirmed live, 2026-07-31),
    and pulling it in would bloat the jupyter image for no benefit at this
    data volume. `cursor.fetchall()` + `cursor.description` is enough for
    dashboard-sized result sets.
    """
    with connection() as conn, conn.cursor() as cur:
        cur.execute(query, params or None)
        columns = [d[0] for d in cur.description]
        return pd.DataFrame(cur.fetchall(), columns=columns)


def table(
    schema: str,
    name: str,
    *,
    limit: int | None = None,
    where: str | None = None,
) -> pd.DataFrame:
    """SELECT * FROM <catalog>.<schema>.<name> [WHERE <where>] [LIMIT <limit>].

    `where`/`limit` are trusted, developer-authored SQL fragments (this is a
    notebook helper for report authors, not a user-facing API) — filter
    *values* coming from Briefer input widgets should still be passed through
    `sql(...)`'s named-parameter binding, not interpolated into `where`.
    """
    q = f"SELECT * FROM {CATALOG}.{schema}.{name}"
    if where:
        q += f" WHERE {where}"
    if limit:
        q += f" LIMIT {int(limit)}"
    return sql(q)


def gold(name: str, *, limit: int | None = None, where: str | None = None) -> pd.DataFrame:
    """One-liner for lakehouse.gold.<name>, e.g. gold('mart_metrics_overall')."""
    return table("gold", name, limit=limit, where=where)


def dq(name: str, *, limit: int | None = None, where: str | None = None) -> pd.DataFrame:
    """One-liner for lakehouse.dq.<name>, e.g. dq('check_results')."""
    return table("dq", name, limit=limit, where=where)
