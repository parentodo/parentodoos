#!/bin/bash
# run-checks: tree
# MODULARITY: every measured file stays inside its line budget in scripts/verify/modularity-budgets.json.
# Preflight ran this check alone, so a file over budget reached dev/build (agent-command-policy.js, 736 lines).
# --staged: findings that a staged path can cause. --all: the whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "MODULARITY: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --all ]; then
  exec node scripts/verify/check-modularity.js
fi
# Deletions count: deleting a file can leave a stale baseline entry or a rule that matches nothing.
# --no-renames lists a moved file as a delete plus an add, so the old path and its baseline entry are checked too.
staged="$(git diff --cached --no-renames --name-only -z | tr '\0' '\n')"
[ -n "$staged" ] || exit 0
printf '%s\n' "$staged" | tr '\n' '\0' | node scripts/verify/check-modularity.js --only-stdin
