#!/bin/bash
# Runs the merge gate this lane's diff needs (scripts/verify/diff-risk.js decides design or
# full) and, when every step passes, records refs/gates/<tier>/<tree> for merge-gate.js.
#   scripts/verify/run-merge-gate.sh [--base dev/build] [--push]
# Run it in the lane worktree after 'git merge dev/build', on a clean tree.
set -euo pipefail

base="dev/build"
push=false
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a branch}"; shift 2 ;;
    --push) push=true; shift ;;
    *) echo "run-merge-gate: unknown option '$1'. Fix: use --base <branch> or --push." >&2; exit 2 ;;
  esac
done

root="$(git rev-parse --show-toplevel)"
cd "$root"
[ -z "$(git status --porcelain)" ] || { echo "run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun." >&2; exit 2; }

plan="$(node scripts/verify/merge-gate.js --plan "$base")"
tier="$(printf '%s\n' "$plan" | sed -n 's/^TIER=//p')"
printf '%s\n' "$plan" | sed -n 's/^REASON=/run-merge-gate: full gate because /p'
echo "run-merge-gate: tier=$tier"
while IFS= read -r step; do
  [ -n "$step" ] || continue
  echo "run-merge-gate: step: $step"
  if ! bash -c "$step"; then
    echo "run-merge-gate: step failed: $step. Fix: make it pass, commit, and rerun; no stamp was written." >&2
    exit 1
  fi
done < <(printf '%s\n' "$plan" | sed -n 's/^STEP=//p')

ref="$(node scripts/verify/merge-gate.js --record "$tier")"
echo "run-merge-gate: recorded $ref"
if [ "$push" = true ]; then
  git push origin "$ref"
  echo "run-merge-gate: on the merging Mac run: git fetch origin 'refs/gates/*:refs/gates/*'"
fi
