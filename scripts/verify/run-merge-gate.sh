#!/bin/bash
# Runs the merge gate this lane's diff needs (scripts/verify/diff-risk.js decides design or
# full) and, when every row passes, records refs/gates/<tier>/<tree> for merge-gate.js.
#   scripts/verify/run-merge-gate.sh [--base dev/build] [--push]
#   scripts/verify/run-merge-gate.sh --fetch-stamps     get the stamps another Mac sent with --push; runs no row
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
    --fetch-stamps) exec git fetch origin 'refs/gates/*:refs/gates/*' ;;
    *) echo "run-merge-gate: unknown option '$1'. Fix: use --base <branch>, --push or --fetch-stamps." >&2; exit 2 ;;
  esac
done

root="$(git rev-parse --show-toplevel)"
cd "$root"
[ -z "$(git status --porcelain)" ] || { echo "run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun." >&2; exit 2; }
# The rows run for minutes, and the preflight row refuses a tree without the functions dependencies, which a fresh
# worktree does not have. So install (once per package-lock.json) and link them before any row runs: a missing
# install then fails here, in the first seconds, with its fix, not after the first rows.
if [ -f functions/package.json ] && ! PARENTODO_CHECK_ROOT="$root" scripts/verify/checks.d/50-functions-tests.sh --link; then
  echo "run-merge-gate: no row ran, because the functions dependencies are not installed (the lines above name why). Fix: apply the Fix above, then rerun." >&2
  exit 2
fi

exec node scripts/verify/gate-runner.js --base "$base" ${push[@]+"${push[@]}"}
