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
  # The list goes through a variable: in a pipe, grep -q exits at the first match and pipefail reads the writer's SIGPIPE as "no match".
  staged="$(node scripts/verify/lib/changed-paths.js --staged)"
  grep -E '^(tokens/|parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/|scripts/tools/(generate-tokens|check-token-contrast|token-contrast))' <<<"$staged" >/dev/null || exit 0
  root="$(mktemp -d)"
  trap 'rm -rf "$root"' EXIT
  git checkout-index --prefix="$root/" -- tokens/tokens.json "$TOKEN_DIR/DSColor.swift" "$TOKEN_DIR/DSFont.swift" "$TOKEN_DIR/DSDimension.swift" \
    scripts/tools/token-contrast-pairs.json scripts/tools/token-contrast-baseline.json
fi
rc=0
node scripts/tools/generate-tokens.js --check --root "$root" >/dev/null 2>&1 || { node scripts/tools/generate-tokens.js --check --root "$root" >&2 || true; rc=1; }
node scripts/tools/check-token-contrast.js --root "$root" || rc=1
exit $rc
