#!/bin/bash
# RAW-XCODEBUILD: scripts and project skills outside scripts/build/ call the xcodebuild wrappers, never raw xcodebuild.
# --staged: run when a staged path can change the result. --all: whole tree.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "RAW-XCODEBUILD: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
staged_matches() { git diff --cached --name-only -z | tr '\0' '\n' | grep -Eq "$1"; }
if [ "$mode" = --staged ]; then
  files=()
  while IFS= read -r -d '' f; do files+=("$f"); done < <(git diff --cached --name-only -z --diff-filter=ACMR)
  staged_matches '^scripts/verify/raw-xcodebuild-baseline\.json$' && exec node scripts/verify/check-raw-xcodebuild.js
  [ ${#files[@]} -gt 0 ] || exit 0
  exec node scripts/verify/check-raw-xcodebuild.js --files "${files[@]}"
fi
exec node scripts/verify/check-raw-xcodebuild.js
