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
  staged="$(git diff --cached --name-only -z --diff-filter=d | tr '\0' '\n')"
  [ -n "$staged" ] || exit 0
  grep -q '^scripts/verify/raw-xcodebuild-baseline\.json$' <<<"$staged" && exec node scripts/verify/check-raw-xcodebuild.js --root "$root"
  files=()
  while IFS= read -r f; do files+=("$f"); done <<<"$staged"
  exec node scripts/verify/check-raw-xcodebuild.js --root "$root" --files "${files[@]}"
fi
exec node scripts/verify/check-raw-xcodebuild.js --root "$root"
