#!/bin/bash
# run-checks: tree
# SIMULATOR-GUARD: every script that picks, boots or targets a simulator calls the M4 guard (scripts/build/lib/m4-simulator).
# --staged: the staged scripts. --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "SIMULATOR-GUARD: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --staged ]; then
  source scripts/verify/lib/select.sh
  select_staged SIMULATOR-GUARD --present
  # A staged copy of this check, of its logic or of the select helper changes the verdict on every script.
  if [ "$SELECT_SCOPE" != all ]; then
    exec node scripts/verify/check-simulator-guard.js --root "$root" --files "${SELECTED[@]}"
  fi
fi
exec node scripts/verify/check-simulator-guard.js --root "$root"
