#!/usr/bin/env bash
# run-checks: tree
# VERIFY_ARCH_PARITY: verify-arch.sh runs SwiftLint with the Xcode build's flags and builds the checker before running it.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    git diff --cached --quiet -- parentodo-ios/project.yml scripts/verify/verify-arch.sh && exit 0 ;;
  --all) ;;
  *) echo "usage: 30-verify-arch-parity.sh --staged|--all" >&2; exit 2 ;;
esac

exec node scripts/verify/check-verify-arch-parity.js
