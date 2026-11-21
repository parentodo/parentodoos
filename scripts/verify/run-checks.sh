#!/usr/bin/env bash
# Runs every git-hook check in scripts/verify/checks.d, in name order. Contract: scripts/verify/checks.d/README
#   scripts/verify/run-checks.sh --staged   # pre-commit: the staged files
#   scripts/verify/run-checks.sh --all      # pre-push and CI: the whole tree
# Fails closed: a check that is not executable, a misnamed *.sh, any exit other than 0, and a run of zero checks all fail.
set -euo pipefail

mode="${1:-}"
if [ $# -ne 1 ] || { [ "$mode" != "--staged" ] && [ "$mode" != "--all" ]; }; then
  echo "usage: run-checks.sh --staged|--all" >&2
  exit 2
fi

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/checks.d"
# The checks verify the repo that holds them. Git exports GIT_DIR and GIT_INDEX_FILE to a hook; when another repo's
# hook calls this runner (an absolute core.hooksPath), those would point the checks at that repo's index.
root="$(cd "$dir/../../.." && pwd -P)"
[ "$(git rev-parse --show-toplevel 2>/dev/null || true)" = "$root" ] || unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
cd "$root"
ran=0
failed=""
shopt -s nullglob
for check in "$dir"/*.sh; do
  name="${check##*/}"
  if [[ ! "$name" =~ ^[0-9][0-9]-[a-z0-9-]+\.sh$ ]]; then
    printf 'RUN-CHECKS: %s is not named <NN>-<name>.sh, so it would never run at scripts/verify/checks.d/%s:1. Fix: rename it to two digits, a dash and a lowercase name, or move a helper out of checks.d.\n' "$name" "$name" >&2
    failed="$failed $name"
    continue
  fi
  ran=$((ran + 1))
  if [ ! -x "$check" ]; then
    printf 'RUN-CHECKS: %s is not executable, so it cannot run at scripts/verify/checks.d/%s:1. Fix: chmod +x scripts/verify/checks.d/%s && git add scripts/verify/checks.d/%s\n' "$name" "$name" "$name" "$name" >&2
    failed="$failed $name"
    continue
  fi
  status=0
  output="$("$check" "$mode" 2>&1)" || status=$?
  if [ "$status" -ne 0 ]; then
    [ -z "$output" ] || printf '%s\n' "$output" >&2
    [ "$status" -eq 1 ] || printf 'RUN-CHECKS: %s ended with exit %s, which is a broken check and not a finding, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and repair the check.\n' "$name" "$status" "$name" "$name" "$mode" >&2
    failed="$failed $name"
  fi
done

if [ "$ran" -eq 0 ]; then
  echo "RUN-CHECKS: no check ran, so nothing was verified, at scripts/verify/checks.d. Fix: restore the checks with git checkout -- scripts/verify/checks.d" >&2
  exit 1
fi
if [ -n "$failed" ]; then
  echo "run-checks: FAILED$failed ($ran checks ran, $mode). Nothing was committed or pushed. Apply each Fix above and run the same git command again." >&2
  exit 1
fi
echo "run-checks: $ran checks passed ($mode)"
