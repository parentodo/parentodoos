#!/usr/bin/env bash
set -euo pipefail
export GIT_NO_REPLACE_OBJECTS=1

refuse() { printf 'review-receipt: %s: %s\n' "$1" "$2" >&2; exit 1; }
[ $# -ge 2 ] || { echo "usage: base-tool.sh <first parent> <review-receipt.sh arguments...>" >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
parent="$(git rev-parse --verify --quiet "$1^{commit}")" || refuse BASE-TOOL "$1 names no commit, so the tool that checks this landing cannot be chosen."
shift
again="Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the same command again."

in_history() {
  local rc=0
  git merge-base --is-ancestor "$1" "$2" || rc=$?
  [ "$rc" -le 1 ] || refuse ANCESTRY "git cannot tell whether ${1:0:12} is in the history of ${2:0:12} (git exit $rc, its error is above), so the tool that checks this landing cannot be chosen, at $1. $again"
  return "$rc"
}
lane_merges_dev_build() {
  local integ
  integ="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}' || true)"
  [ -n "$integ" ] && ! in_history "$parent" "$integ" && ! in_history "$integ" "$parent"
}

parent_predates_base_tool() {
  local held
  held="$(git ls-tree --full-tree --name-only "$parent" -- scripts/review/base-tool.sh)" \
    || refuse BASE-TOOL "git cannot read the tree of ${parent:0:12} (its error is above), so the tool that checks this landing cannot be chosen, at $parent. $again"
  [ -z "$held" ]
}

if lane_merges_dev_build || parent_predates_base_tool; then
  exec bash "$here/review-receipt.sh" "$@"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$(git rev-parse --show-toplevel)" archive "$parent" scripts/review scripts/verify | tar -x -C "$tmp" \
  || refuse BASE-TOOL "the tool of ${parent:0:12} cannot be read from git history (git archive or tar failed, its error is above), so nothing can check this landing, at $parent. Fix: run the same command again; if it fails again, git fsck --connectivity-only names the missing objects."
bash "$tmp/scripts/review/review-receipt.sh" "$@"
