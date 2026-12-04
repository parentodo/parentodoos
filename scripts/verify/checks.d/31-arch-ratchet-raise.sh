#!/usr/bin/env bash
# run-checks: outside
# run-checks: track A
# ARCH_RATCHET_RAISED: the ArchitectureRules ratchet baseline may only shrink.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    source scripts/verify/lib/select.sh
    select_staged ARCH_RATCHET_RAISED -- scripts/verify/arch-ratchet-baseline.json ;;
  --all) ;;
  *) echo "usage: 31-arch-ratchet-raise.sh --staged|--all" >&2; exit 2 ;;
esac

exec node scripts/verify/check-arch-ratchet-raise.js "$1"
