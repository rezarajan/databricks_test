#!/usr/bin/env -S uv run python
# /// script
# requires-python = ">=3.9"
# dependencies = ["requests>=2.31"]
# ///
"""Import the reporting/superset/assets/ bundle into a running Superset instance.

Usage:
    uv run python import_assets.py            # zips assets/ and imports (overwrite=true)
    uv run python import_assets.py --verify-only

Idempotent: Superset's asset import with overwrite=true replaces existing
assets matched by UUID, so re-running this script against the same Superset
instance is safe and converges to the same state (the whole point of using
hardcoded, deterministic UUIDs in assets/ -- see README.md).

Env vars (dev defaults match .env.example):
    SUPERSET_URL               default http://localhost:8088
    SUPERSET_ADMIN_USERNAME     default admin   (SUPERSET_ADMIN_USER also accepted)
    SUPERSET_ADMIN_PASSWORD    default admin_dev_password
    SUPERSET_DB_VARIANT        default "trino" (unset behaves identically to
                                unset). "databricks" swaps in
                                databases/lakehouse.databricks.yaml (Azure
                                Databricks SQL warehouse) in place of the
                                default databases/lakehouse.yaml (local
                                Trino). Exactly one database asset is ever
                                zipped -- the two lakehouse.*.yaml files
                                share the same uuid, so only one may be
                                present or Superset's import sees duplicate
                                UUIDs.

    When SUPERSET_DB_VARIANT=databricks, the real access token must also be
    supplied out-of-band -- the committed lakehouse.databricks.yaml's
    sqlalchemy_uri carries Superset's own masked-password sentinel
    (databricks://token:XXXXXXXXXX@...), never the real PAT. Superset's
    /api/v1/assets/import/ validates (superset/databases/schemas.py
    ImportV1DatabaseSchema.validate_password) that a database whose URI has a
    masked password AND does not already exist in Superset's metadata DB has
    its real password supplied via the multipart `passwords` field (a JSON
    map of in-bundle path -> password, keyed by the path *after* the
    top-level directory is stripped, e.g. "databases/lakehouse.yaml" --
    confirmed from superset/commands/importers/v1/utils.py's
    get_contents_from_bundle/remove_root and load_configs). Omitting it is
    why a first-time databricks import 500s with an empty-bodied
    CommandInvalidError. Source the token via (checked in this order):
      1. SUPERSET_DATABRICKS_TOKEN env var
      2. `az keyvault secret show` against AZURE_KEY_VAULT_NAME (default
         kv-edu-dev-eus-01) / AZURE_KEY_VAULT_SECRET_NAME (default
         databricks-superset-pat) -- never hard-coded.
    The token is also injected at connection time by superset_config.py's
    SQLALCHEMY_CUSTOM_PASSWORD_STORE hook (env var DATABRICKS_TOKEN inside
    the container) -- supplying it at import time too is belt-and-suspenders
    so the masked-password validation itself doesn't block the import, and
    keeps Superset's own encrypted_password field consistent with what's
    actually used at query time.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import subprocess
import sys
import zipfile
from pathlib import Path

import requests

HERE = Path(__file__).resolve().parent
ASSETS_DIR = HERE / "assets"

SUPERSET_URL = os.environ.get("SUPERSET_URL", "http://localhost:8088").rstrip("/")
ADMIN_USER = os.environ.get(
    "SUPERSET_ADMIN_USERNAME", os.environ.get("SUPERSET_ADMIN_USER", "admin")
)
ADMIN_PASSWORD = os.environ.get("SUPERSET_ADMIN_PASSWORD", "admin_dev_password")

# Which databases/lakehouse.*.yaml variant to zip as assets/databases/lakehouse.yaml.
# Both variants share the same uuid (a5bf93fa-...), so exactly one is ever
# included -- the other 16 datasets/16 charts/3 dashboards reference the
# database purely by that uuid and need no changes to swap backends.
DB_VARIANT = os.environ.get("SUPERSET_DB_VARIANT", "trino").strip().lower()
DB_VARIANT_FILENAMES = {
    "trino": "lakehouse.yaml",
    "databricks": "lakehouse.databricks.yaml",
}

# Dashboard slugs expected to exist after a successful import (see
# assets/dashboards/*.yaml -- slug is the stable identifier used for
# verification since numeric dashboard IDs are instance-specific).
EXPECTED_DASHBOARD_SLUGS = [
    "executive-overview",
    "attendance-operations",
    "data-quality",
    "intervention-impact",
]

# In-bundle path (post root-stripping, per get_contents_from_bundle) of the
# database asset that needs a real password supplied out-of-band when its
# sqlalchemy_uri carries Superset's masked-password sentinel.
DATABRICKS_DB_BUNDLE_PATH = "databases/lakehouse.yaml"

AZURE_KEY_VAULT_NAME = os.environ.get("AZURE_KEY_VAULT_NAME", "kv-edu-dev-eus-01")
AZURE_KEY_VAULT_SECRET_NAME = os.environ.get(
    "AZURE_KEY_VAULT_SECRET_NAME", "databricks-superset-pat"
)


def resolve_databricks_token() -> str:
    """Real Databricks PAT for the `passwords` field of the assets import,
    never hard-coded. Checked in order: SUPERSET_DATABRICKS_TOKEN env var,
    then `az keyvault secret show` (requires an authenticated `az` session)."""
    token = os.environ.get("SUPERSET_DATABRICKS_TOKEN")
    if token:
        return token
    try:
        result = subprocess.run(
            [
                "az", "keyvault", "secret", "show",
                "--vault-name", AZURE_KEY_VAULT_NAME,
                "--name", AZURE_KEY_VAULT_SECRET_NAME,
                "--query", "value", "-o", "tsv",
            ],
            capture_output=True, text=True, check=True, timeout=30,
        )
    except (subprocess.CalledProcessError, FileNotFoundError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(
            "SUPERSET_DB_VARIANT=databricks requires the real access token: set "
            "SUPERSET_DATABRICKS_TOKEN, or run with an authenticated `az` CLI so "
            f"`az keyvault secret show --vault-name {AZURE_KEY_VAULT_NAME} "
            f"--name {AZURE_KEY_VAULT_SECRET_NAME}` can resolve it."
        ) from exc
    return result.stdout.strip()


class SupersetClient:
    def __init__(self, base_url: str, username: str, password: str):
        self.base_url = base_url
        self.session = requests.Session()
        self.access_token = self._login(username, password)
        self.csrf_token = self._fetch_csrf_token()

    def _login(self, username: str, password: str) -> str:
        resp = self.session.post(
            f"{self.base_url}/api/v1/security/login",
            json={
                "username": username,
                "password": password,
                "provider": "db",
                "refresh": True,
            },
            timeout=30,
        )
        resp.raise_for_status()
        return resp.json()["access_token"]

    def _fetch_csrf_token(self) -> str:
        resp = self.session.get(
            f"{self.base_url}/api/v1/security/csrf_token/",
            headers={"Authorization": f"Bearer {self.access_token}"},
            timeout=30,
        )
        resp.raise_for_status()
        return resp.json()["result"]

    def _headers(self) -> dict:
        return {
            "Authorization": f"Bearer {self.access_token}",
            "X-CSRFToken": self.csrf_token,
            "Referer": self.base_url,
        }

    def import_assets(
        self,
        zip_bytes: bytes,
        overwrite: bool = True,
        passwords: dict[str, str] | None = None,
    ) -> requests.Response:
        # /api/v1/assets/import/ takes the zip in a field named `bundle`
        # (`formData` is the field name for the per-type /import/ endpoints).
        # The assets endpoint always overwrites; `overwrite` is accepted only
        # by the per-type endpoints, so it is not sent here.
        files = {"bundle": ("assets.zip", zip_bytes, "application/zip")}
        data: dict[str, str] = {}
        if passwords:
            # JSON map of in-bundle path -> real password, required when a
            # database's sqlalchemy_uri carries Superset's masked-password
            # sentinel and the database doesn't already exist by uuid (see
            # module docstring / ImportV1DatabaseSchema.validate_password).
            data["passwords"] = json.dumps(passwords)
        return self.session.post(
            f"{self.base_url}/api/v1/assets/import/",
            headers=self._headers(),
            files=files,
            data=data,
            timeout=120,
        )

    def get_dashboard(self, slug: str) -> requests.Response:
        return self.session.get(
            f"{self.base_url}/api/v1/dashboard/{slug}",
            headers=self._headers(),
            timeout=30,
        )


def build_zip(assets_dir: Path, db_variant: str = DB_VARIANT) -> bytes:
    """Zip assets/ with paths rooted at 'assets/...' inside the archive, as
    required by /api/v1/assets/import/ (it expects a top-level directory
    matching the asset type layout: databases/, datasets/, charts/,
    dashboards/, metadata.yaml).

    Exactly one databases/lakehouse.*.yaml variant is included, written into
    the zip as the canonical assets/databases/lakehouse.yaml regardless of
    its source filename -- see DB_VARIANT_FILENAMES. Default (db_variant
    unset / "trino") reproduces the original behavior exactly: only
    databases/lakehouse.yaml existed before the Databricks variant was
    added, so this is a no-op for that path.
    """
    if db_variant not in DB_VARIANT_FILENAMES:
        raise ValueError(
            f"Unknown SUPERSET_DB_VARIANT={db_variant!r}; "
            f"expected one of {sorted(DB_VARIANT_FILENAMES)}"
        )
    selected_db_file = assets_dir / "databases" / DB_VARIANT_FILENAMES[db_variant]
    excluded_db_files = {
        assets_dir / "databases" / fname
        for variant, fname in DB_VARIANT_FILENAMES.items()
        if variant != db_variant
    }

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(assets_dir.rglob("*")):
            if not path.is_file() or path in excluded_db_files:
                continue
            if path == selected_db_file:
                arcname = Path("assets/databases/lakehouse.yaml")
            else:
                arcname = Path("assets") / path.relative_to(assets_dir)
            zf.write(path, arcname)
    return buf.getvalue()


def verify_dashboards(client: SupersetClient) -> bool:
    ok = True
    for slug in EXPECTED_DASHBOARD_SLUGS:
        resp = client.get_dashboard(slug)
        if resp.status_code == 200:
            title = resp.json().get("result", {}).get("dashboard_title", "?")
            print(f"  OK   {slug!r:28s} -> {title!r}")
        else:
            ok = False
            print(f"  FAIL {slug!r:28s} -> HTTP {resp.status_code}: {resp.text[:200]}")
    return ok


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--verify-only", action="store_true",
        help="Skip import, only check that the 3 dashboards exist.",
    )
    parser.add_argument(
        "--no-overwrite", action="store_true",
        help="Import without overwrite=true (will fail if assets already exist).",
    )
    args = parser.parse_args()

    if not ASSETS_DIR.is_dir():
        print(f"ERROR: {ASSETS_DIR} not found", file=sys.stderr)
        return 2

    print(f"Superset: {SUPERSET_URL}  (user={ADMIN_USER})")
    print(f"DB variant: {DB_VARIANT!r} -> databases/{DB_VARIANT_FILENAMES.get(DB_VARIANT, '?')}")
    try:
        client = SupersetClient(SUPERSET_URL, ADMIN_USER, ADMIN_PASSWORD)
    except requests.exceptions.RequestException as exc:
        print(f"ERROR: could not reach/login to Superset at {SUPERSET_URL}: {exc}", file=sys.stderr)
        print("Superset is not up. Live import is UNTESTED in this environment "
              "-- re-run this script once slice C's stack is running.", file=sys.stderr)
        return 1

    if not args.verify_only:
        zip_bytes = build_zip(ASSETS_DIR)
        print(f"Zipped {ASSETS_DIR} -> {len(zip_bytes)} bytes")

        passwords: dict[str, str] | None = None
        if DB_VARIANT == "databricks":
            try:
                token = resolve_databricks_token()
            except RuntimeError as exc:
                print(f"ERROR: {exc}", file=sys.stderr)
                return 1
            passwords = {DATABRICKS_DB_BUNDLE_PATH: token}
            print(f"Resolved Databricks token for {DATABRICKS_DB_BUNDLE_PATH!r} "
                  f"(length={len(token)}, value not printed)")

        resp = client.import_assets(
            zip_bytes, overwrite=not args.no_overwrite, passwords=passwords,
        )
        if resp.status_code not in (200, 201):
            print(f"IMPORT FAILED: HTTP {resp.status_code}\n{resp.text}", file=sys.stderr)
            return 1
        print(f"Import OK: HTTP {resp.status_code}")

    print("Verifying dashboards exist:")
    ok = verify_dashboards(client)
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
