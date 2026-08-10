#!/usr/bin/env bash
# Verify local prerequisites for the education data platform and print
# actionable install hints for anything missing. Also creates .env from
# .env.example if it doesn't exist yet. Safe to re-run.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

missing=0

check() {
  local name="$1" cmd="$2" version_args="$3" hint="$4"
  if command -v "$cmd" >/dev/null 2>&1; then
    local version
    # shellcheck disable=SC2086
    version="$("$cmd" $version_args 2>&1 | head -n1 || true)"
    printf '  [ok]      %-10s %s\n' "$name" "$version"
  else
    printf '  [MISSING] %-10s install hint: %s\n' "$name" "$hint"
    missing=$((missing + 1))
  fi
}

echo "Checking local prerequisites..."
check just just "--version" "cargo install just  (or https://github.com/casey/just#installation)"
check uv   uv   "--version" "curl -LsSf https://astral.sh/uv/install.sh | sh"
check tofu tofu "version"   "https://opentofu.org/docs/intro/install/ — if already installed to ~/.local/bin/tofu, ensure it's on PATH (e.g. add 'set -gx PATH \$HOME/.local/bin \$PATH' to fish config)"
check az   az   "version"   "https://learn.microsoft.com/cli/azure/install-azure-cli — needed to mint Lakebase OAuth DB credentials and run tofu against Azure"
check jj   jj   "--version" "https://jj-vcs.github.io/jj/latest/install-and-setup/ — repo is jj-managed (colocated with git)"
check dbt  dbt  "--version" "https://docs.getdbt.com/docs/fusion/install-fusion — local engine is dbt Fusion (v2); transform/dbt's uv env mirrors the cloud job's pinned dbt-core instead"

# .env from .env.example
if [[ ! -f "$REPO_ROOT/.env" ]]; then
  if [[ -f "$REPO_ROOT/.env.example" ]]; then
    cp "$REPO_ROOT/.env.example" "$REPO_ROOT/.env"
    echo "  [ok]      created .env from .env.example"
  else
    echo "  [MISSING] .env.example not found at repo root — cannot create .env"
    missing=$((missing + 1))
  fi
else
  echo "  [ok]      .env already exists"
fi

echo
if [[ "$missing" -gt 0 ]]; then
  echo "bootstrap: $missing issue(s) found. Resolve them before continuing."
  exit 1
fi
echo "bootstrap: OK. Next: just lakebase-seed / just admissions-load / just dbt-build"
