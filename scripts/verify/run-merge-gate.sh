#!/bin/bash
# Runs the merge gate this lane's diff needs (scripts/verify/diff-risk.js decides design or
# full) and, when every row passes, records refs/gates/<tier>/<tree> for merge-gate.js.
#   scripts/verify/run-merge-gate.sh [--base dev/build] [--push]
# Run it in the lane worktree after 'git merge dev/build', on a clean tree. gate-runner.js runs the rows at once,
# except a row diff-risk.js AFTER orders after another (PARENTODO_GATE_JOBS limits them), logs each row to its own
# file and skips rows that passed on this tree before (PARENTODO_GATE_NO_CACHE=1 runs them all).
set -euo pipefail

base="dev/build"
push=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a branch}"; shift 2 ;;
    --push) push=(--push); shift ;;
    *) echo "run-merge-gate: unknown option '$1'. Fix: use --base <branch> or --push." >&2; exit 2 ;;
  esac
done

root="$(git rev-parse --show-toplevel)"
cd "$root"
[ -z "$(git status --porcelain)" ] || { echo "run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun." >&2; exit 2; }

exec node scripts/verify/gate-runner.js --base "$base" ${push[@]+"${push[@]}"}
