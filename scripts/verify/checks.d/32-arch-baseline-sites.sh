#!/usr/bin/env bash
# run-checks: push-range
# run-checks: tree
# run-checks: toolchain swift --version
# run-checks: runner scripts/verify/checks.d/11-architecture.sh
# run-checks: runner scripts/build/build-paths.sh
# run-checks: track A
# ARCH_BASELINE_SITES: a commit that changes only scripts/verify/arch-ratchet-baseline.json still runs the
# architecture checker, so a count set below the real number of sites fails at commit time, not later in Xcode.
# 11-architecture.sh --staged looks only at Swift files, so this entry runs it on the whole tree.
set -euo pipefail
# run-checks: dynamic scripts/verify/checks.d/32-arch-baseline-sites.sh:31 "$check" -> scripts/verify/checks.d/11-architecture.sh
# run-checks: dynamic scripts/verify/checks.d/11-architecture.sh:86 "$binary" -> none
# run-checks: dynamic scripts/verify/checks.d/11-architecture.sh:33 swift -> none
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    source scripts/verify/lib/select.sh
    select_staged ARCH_BASELINE_SITES -- scripts/verify/arch-ratchet-baseline.json ;;
  --all)
    exit 0 ;;  # green-ok: 11-architecture.sh --all judges the whole tree in the same run; this entry only adds the commit that stages the baseline alone
  *) echo "usage: 32-arch-baseline-sites.sh --staged|--all" >&2; exit 2 ;;
esac

check=scripts/verify/checks.d/11-architecture.sh
if [ ! -x "$check" ]; then
  echo "ARCH_BASELINE_SITES: the baseline changed but $check is missing, so its counts cannot be checked against the sources, at scripts/verify/arch-ratchet-baseline.json:1. Fix: merge dev/build into this branch (git merge dev/build), which brings $check."
  exit 1
fi
exec "$check" --all
