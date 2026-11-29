#!/usr/bin/env bash
# run-checks: tree
# VERIFY_ARCH_PARITY: verify-arch.sh runs checks 10, 11, 14 and 15, check 10 runs SwiftLint with the Xcode build's flags, and
# check 11 builds the architecture checker before it runs it.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    git diff --cached --quiet -- parentodo-ios/project.yml scripts/verify/verify-arch.sh scripts/verify/checks.d/10-swiftlint.sh scripts/verify/checks.d/11-architecture.sh && exit 0 ;;
  --all) ;;
  *) echo "usage: 30-verify-arch-parity.sh --staged|--all" >&2; exit 2 ;;
esac

exec node scripts/verify/check-verify-arch-parity.js
