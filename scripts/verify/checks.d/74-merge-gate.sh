#!/bin/bash
# MERGE-GATE: a merge into dev/build needs a passing gate for its tree, sized by diff-risk (design or full).
# --staged: run when a staged path can change the result. --all: whole tree.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "MERGE-GATE: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
staged_matches() { git diff --cached --name-only -z | tr '\0' '\n' | grep -Eq "$1"; }
# --staged acts on a merge being concluded on dev/build; --all on merges about to be pushed from dev/build.
exec node scripts/verify/merge-gate.js "$mode"
