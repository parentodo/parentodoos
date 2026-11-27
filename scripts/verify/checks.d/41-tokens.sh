#!/usr/bin/env bash
# run-checks: tree
# TOKENS: generated DSColor/DSFont/DSDimension must match tokens/tokens.json, and token pairs must keep WCAG contrast.
# Contract: scripts/verify/checks.d runner passes --staged or --all.
#   --all     checks the working tree
#   --staged  checks the git index (what will be committed), so a staged tokens.json with unstaged generated files fails
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
mode="${1:---all}"
root="."
TOKEN_DIR=parentodo-ios/Parentodo/Sources/DesignSystem/Tokens
if [ "$mode" = "--staged" ]; then
  source scripts/verify/lib/select.sh
  select_staged TOKENS -- tokens/ parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/ 'scripts/tools/generate-tokens*' 'scripts/tools/check-token-contrast*' 'scripts/tools/token-contrast*'
  root="$(mktemp -d)"
  trap 'rm -rf "$root"' EXIT
  git checkout-index --prefix="$root/" -- tokens/tokens.json "$TOKEN_DIR/DSColor.swift" "$TOKEN_DIR/DSFont.swift" "$TOKEN_DIR/DSDimension.swift" \
    scripts/tools/token-contrast-pairs.json scripts/tools/token-contrast-baseline.json
fi
rc=0
node scripts/tools/generate-tokens.js --check --root "$root" >/dev/null 2>&1 || { node scripts/tools/generate-tokens.js --check --root "$root" >&2 || true; rc=1; }  # green-ok: the second run only prints the failure of the first, and rc=1 records it
node scripts/tools/check-token-contrast.js --root "$root" || rc=1
exit $rc
