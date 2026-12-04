#!/bin/bash
# run-checks: tree
# run-checks: toolchain ruby --version
# run-checks: track B
# GATE-NO-SKIP: no script the merge gate runs reads a stamp, pass or cache outside a MERGE_GATE branch.
# --staged: run when a staged path is under a folder it follows (scripts, parentodo-ios/scripts, parentodo-ios/project.yml,
# .agents/skills, functions/tools). --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "GATE-NO-SKIP: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --staged ]; then
  # Deletions count: removing a file the gate follows is a finding.
  source scripts/verify/lib/select.sh
  select_staged GATE-NO-SKIP -- scripts parentodo-ios/scripts parentodo-ios/project.yml .agents/skills functions/tools
fi
exec node scripts/verify/check-gate-no-skip.js --root "$root"
