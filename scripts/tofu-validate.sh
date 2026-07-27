#!/usr/bin/env bash
# Validate every OpenTofu module and environment under infra/azure/ without
# any Azure/Databricks credentials: `tofu fmt -check`, `tofu init
# -backend=false`, `tofu validate` for each. Exits non-zero on any failure
# and prints a summary at the end.
set -u
set -o pipefail

export PATH="$HOME/.local/bin:$PATH"

# Share a provider plugin cache across every module/env directory so
# `tofu init -backend=false` only downloads each provider version once,
# instead of once per module (there are 15+ module dirs sharing the same
# 3 providers).
export TF_PLUGIN_CACHE_DIR="${TF_PLUGIN_CACHE_DIR:-$HOME/.cache/tofu-plugin-cache}"
mkdir -p "${TF_PLUGIN_CACHE_DIR}"

if ! command -v tofu >/dev/null 2>&1; then
  echo "ERROR: 'tofu' not found on PATH (expected at ~/.local/bin/tofu)." >&2
  exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
azure_root="${repo_root}/infra/azure"

if [[ ! -d "${azure_root}" ]]; then
  echo "ERROR: ${azure_root} not found." >&2
  exit 1
fi

echo "Using tofu: $(command -v tofu) ($(tofu version | head -n1))"
echo

# fmt -check -recursive once for the whole tree (fast, catches formatting
# drift anywhere under infra/azure/ in a single pass).
fmt_failed=0
echo "==> tofu fmt -check -recursive (infra/azure/)"
if ! tofu fmt -check -recursive -diff "${azure_root}"; then
  echo "FAIL: tofu fmt -check found unformatted file(s) above." >&2
  fmt_failed=1
else
  echo "OK"
fi
echo

# Discover every module + env directory: any directory containing at least
# one *.tf file, excluding .terraform work dirs.
mapfile -t targets < <(find "${azure_root}" -type f -name '*.tf' \
  -not -path '*/.terraform/*' \
  -exec dirname {} \; | sort -u)

if [[ "${#targets[@]}" -eq 0 ]]; then
  echo "ERROR: no .tf files found under ${azure_root}." >&2
  exit 1
fi

declare -a failed=()
declare -a passed=()
declare -a via_env=()

for dir in "${targets[@]}"; do
  rel="${dir#"${repo_root}"/}"
  echo "==> ${rel}"

  # Modules that declare provider configuration_aliases cannot be validated
  # standalone (a long-standing terraform/tofu limitation: the aliased
  # provider config only exists in the calling environment). They are fully
  # validated through envs/* composition, which passes real provider configs.
  if grep -rqs 'configuration_aliases' "${dir}"/*.tf; then
    echo "SKIP standalone validate (configuration_aliases; covered by envs/*)"
    via_env+=("${rel}")
    echo
    continue
  fi

  if ! (cd "${dir}" && tofu init -backend=false -input=false -no-color >/tmp/tofu-validate-init.$$ 2>&1); then
    echo "FAIL: tofu init -backend=false" >&2
    cat /tmp/tofu-validate-init.$$ >&2
    rm -f /tmp/tofu-validate-init.$$
    failed+=("${rel}")
    echo
    continue
  fi
  rm -f /tmp/tofu-validate-init.$$

  if ! (cd "${dir}" && tofu validate -no-color); then
    echo "FAIL: tofu validate" >&2
    failed+=("${rel}")
  else
    echo "OK"
    passed+=("${rel}")
  fi
  echo
done

echo "=============================================="
echo "Summary: ${#passed[@]} passed, ${#failed[@]} failed, ${#via_env[@]} validated-via-env (of ${#targets[@]} targets)"
if [[ "${#passed[@]}" -gt 0 ]]; then
  printf '  PASS  %s\n' "${passed[@]}"
fi
if [[ "${#via_env[@]}" -gt 0 ]]; then
  printf '  VIA-ENV  %s\n' "${via_env[@]}"
fi
if [[ "${#failed[@]}" -gt 0 ]]; then
  printf '  FAIL  %s\n' "${failed[@]}"
fi
if [[ "${fmt_failed}" -ne 0 ]]; then
  echo "  FAIL  tofu fmt -check -recursive"
fi
echo "=============================================="

if [[ "${#failed[@]}" -gt 0 || "${fmt_failed}" -ne 0 ]]; then
  exit 1
fi

exit 0
