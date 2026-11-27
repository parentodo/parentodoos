#!/bin/bash
# run-checks: tree
# RAW-XCODEBUILD: scripts and project skills outside scripts/build/ call the xcodebuild wrappers, never raw xcodebuild.
# --staged: run when a staged path can change the result. --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "RAW-XCODEBUILD: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --staged ]; then
  source scripts/verify/lib/select.sh
  select_staged RAW-XCODEBUILD --present
  for f in "${SELECTED[@]}"; do
    [ "$f" != scripts/verify/raw-xcodebuild-baseline.json ] || exec node scripts/verify/check-raw-xcodebuild.js --root "$root"
  done
  exec node scripts/verify/check-raw-xcodebuild.js --root "$root" --files "${SELECTED[@]}"
fi
exec node scripts/verify/check-raw-xcodebuild.js --root "$root"
