#!/usr/bin/env bash
# GUIDE_RULES: see scripts/tools/gen-guide-rules.mjs. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
# --staged runs only when the commit touches the Guide bundle or the tool; --all always runs (under a second).
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
case "${1:---all}" in
  --staged)
    staged="$(git diff --cached --name-only --diff-filter=d)"
    if ! printf '%s\n' "$staged" | grep -qE '^(parentodo-ios/Parentodo/Resources/guides/|scripts/tools/gen-guide-rules\.mjs$)'; then
      exit 0
    fi
    ;;
  --all) ;;
  *) echo "usage: 44-guide-rules.sh --staged | --all" >&2; exit 2 ;;
esac
exec node scripts/tools/gen-guide-rules.mjs --check
