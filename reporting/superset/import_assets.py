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
"""

from __future__ import annotations

import argparse
import io
import os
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

# Dashboard slugs expected to exist after a successful import (see
# assets/dashboards/*.yaml -- slug is the stable identifier used for
# verification since numeric dashboard IDs are instance-specific).
EXPECTED_DASHBOARD_SLUGS = [
    "executive-overview",
    "attendance-operations",
    "data-quality",
]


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

    def import_assets(self, zip_bytes: bytes, overwrite: bool = True) -> requests.Response:
        # /api/v1/assets/import/ takes the zip in a field named `bundle`
        # (`formData` is the field name for the per-type /import/ endpoints).
        # The assets endpoint always overwrites; `overwrite` is accepted only
        # by the per-type endpoints, so it is not sent here.
        files = {"bundle": ("assets.zip", zip_bytes, "application/zip")}
        data: dict[str, str] = {}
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


def build_zip(assets_dir: Path) -> bytes:
    """Zip assets/ with paths rooted at 'assets/...' inside the archive, as
    required by /api/v1/assets/import/ (it expects a top-level directory
    matching the asset type layout: databases/, datasets/, charts/,
    dashboards/, metadata.yaml)."""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(assets_dir.rglob("*")):
            if path.is_file():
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
        resp = client.import_assets(zip_bytes, overwrite=not args.no_overwrite)
        if resp.status_code not in (200, 201):
            print(f"IMPORT FAILED: HTTP {resp.status_code}\n{resp.text}", file=sys.stderr)
            return 1
        print(f"Import OK: HTTP {resp.status_code}")

    print("Verifying dashboards exist:")
    ok = verify_dashboards(client)
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
