#!/bin/bash
# run-checks: tree
# run-checks: track B
# SKILL-REFS: every test id, path, script and simulator a project skill names must exist.
# --staged: run when a staged path can change the result. --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "SKILL-REFS: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --staged ]; then
  # Deletions count: removing a file a skill, a link or a hook needs is a finding.
  source scripts/verify/lib/select.sh
  select_staged SKILL-REFS -- .agents/skills/ parentodo-ios/ParentodoTests/ parentodo-ios/ParentodoUITests/ scripts/ ':(glob)parentodo-ios/*.swift'
fi
exec node scripts/verify/check-skill-references.js --root "$root"
