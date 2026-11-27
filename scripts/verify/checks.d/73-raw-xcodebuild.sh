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
  # A staged baseline, like a staged copy of this check, of its logic or of the select helper (SELECT_SCOPE), changes
  # the verdict on every file. So does a deleted one, which only a selection with the deleted paths holds.
  select_staged RAW-XCODEBUILD
  widen="$SELECT_SCOPE"
  for f in "${SELECTED[@]}"; do
    [ "$f" != scripts/verify/raw-xcodebuild-baseline.json ] || widen=all
  done
  if [ "$widen" != all ]; then
    select_staged RAW-XCODEBUILD --present
    exec node scripts/verify/check-raw-xcodebuild.js --root "$root" --files "${SELECTED[@]}"
  fi
fi
exec node scripts/verify/check-raw-xcodebuild.js --root "$root"
