#!/usr/bin/env bash
# run-checks: outside
# ARCH_RATCHET_RAISED: the ArchitectureRules ratchet baseline may only shrink.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    git diff --cached --quiet -- scripts/verify/arch-ratchet-baseline.json && exit 0 ;;
  --all) ;;
  *) echo "usage: 31-arch-ratchet-raise.sh --staged|--all" >&2; exit 2 ;;
esac

exec node scripts/verify/check-arch-ratchet-raise.js "$1"
