#!/usr/bin/env bash
# TOKENS: generated DSColor/DSFont/DSDimension must match tokens/tokens.json, and token pairs must keep WCAG contrast.
# Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
mode="${1:---all}"
if [ "$mode" = "--staged" ]; then
  if ! git diff --cached --name-only -z | tr '\0' '\n' | grep -qE '^(tokens/|parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/|scripts/tools/(generate-tokens|check-token-contrast|token-contrast))'; then
    exit 0
  fi
fi
rc=0
node scripts/tools/generate-tokens.js --check >/dev/null || { node scripts/tools/generate-tokens.js --check >&2 || true; rc=1; }
node scripts/tools/check-token-contrast.js || rc=1
exit $rc
