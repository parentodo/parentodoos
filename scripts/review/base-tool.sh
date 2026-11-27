#!/usr/bin/env bash
# The tool that checks a landing is the one its first parent holds. A lane can change scripts/review in its own range,
# and the hooks run from the merged tree, so the copy beside this file may be the lane's. The hooks and
# check-review-receipts.sh call review-receipt.sh through here:
#   base-tool.sh <first parent> <review-receipt.sh arguments...>
# When <first parent> holds this file, its own scripts/review and scripts/verify are taken from git history and its
# review-receipt.sh runs. The copy beside this file runs in two cases only. A commit from before this file holds a tool
# that was never the judge of a later landing. And a first parent that has left local dev/build (not in its history,
# and not holding its tip, as a train branch does) is a lane that merges dev/build into itself: it lands nothing on
# dev/build, and its tool may be older than the receipts it reads. Only a clean "no" from git picks that copy. A git or
# tar failure refuses (ANCESTRY, BASE-TOOL).
set -euo pipefail
export GIT_NO_REPLACE_OBJECTS=1

refuse() { printf 'review-receipt: %s: %s\n' "$1" "$2" >&2; exit 1; }
[ $# -ge 2 ] || { echo "usage: base-tool.sh <first parent> <review-receipt.sh arguments...>" >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
parent="$(git rev-parse --verify --quiet "$1^{commit}")" || refuse BASE-TOOL "$1 names no commit, so the tool that checks this landing cannot be chosen."
shift
again="Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the same command again."

# in_history <a> <b>: whether <a> is in the history of <b>. Any git answer but yes or no refuses, with the code
# review-receipt.sh gives the same failure.
in_history() {
  local rc=0
  git merge-base --is-ancestor "$1" "$2" || rc=$?
  [ "$rc" -le 1 ] || refuse ANCESTRY "git cannot tell whether ${1:0:12} is in the history of ${2:0:12} (git exit $rc, its error is above), so the tool that checks this landing cannot be chosen, at $1. $again"
  return "$rc"
}
integ="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}' || true)"
if [ -n "$integ" ] && ! in_history "$parent" "$integ" && ! in_history "$integ" "$parent"; then
  exec bash "$here/review-receipt.sh" "$@"
fi
held="$(git ls-tree --full-tree --name-only "$parent" -- scripts/review/base-tool.sh)" \
  || refuse BASE-TOOL "git cannot read the tree of ${parent:0:12} (its error is above), so the tool that checks this landing cannot be chosen, at $parent. $again"
[ -n "$held" ] || exec bash "$here/review-receipt.sh" "$@"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$(git rev-parse --show-toplevel)" archive "$parent" scripts/review scripts/verify | tar -x -C "$tmp" \
  || refuse BASE-TOOL "the tool of ${parent:0:12} cannot be read from git history (git archive or tar failed, its error is above), so nothing can check this landing, at $parent. Fix: run the same command again; if it fails again, git fsck --connectivity-only names the missing objects."
bash "$tmp/scripts/review/review-receipt.sh" "$@"
