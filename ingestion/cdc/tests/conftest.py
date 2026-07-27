from __future__ import annotations

import json
from pathlib import Path

import pytest

FIXTURES_DIR = Path(__file__).parent / "fixtures"
REPO_ROOT = Path(__file__).parents[3]


@pytest.fixture
def load_fixture():
    def _load(name: str) -> dict:
        with (FIXTURES_DIR / name).open() as f:
            return json.load(f)

    return _load
