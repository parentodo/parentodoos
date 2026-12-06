#!/bin/bash
# Fast-forwards dev/build to a lane head, once the merge gate its diff needs passed on the head's exact tree.
#   scripts/verify/land-ff.sh <head>
# Run it in the dev/build checkout. git runs no hook on a fast-forward, so this is its gate check: merge-gate.js
# --plan sizes the gate from the tier tool of base..head (t0, t1, t2, design, full or calendar), merge-gate.js
# gatePassed looks for a stamp of an accepting kind (a calendar stamp covers full, design and the short gates; a full
# stamp does not cover calendar) on the head's exact tree, and only then does git merge --ff-only run. Both come from the
# committed dev/build, never from the head being landed or from the checkout's files. Exit 1 on a refusal (dev/build
# unchanged), 2 on wrong usage.
set -euo pipefail

refuse() { echo "land-ff: $1" >&2; exit 1; }
[ $# -eq 1 ] || { echo "usage: scripts/verify/land-ff.sh <head>" >&2; exit 2; }

cd "$(git rev-parse --show-toplevel)"
[ "$(git symbolic-ref --quiet HEAD || true)" = refs/heads/dev/build ] ||
  refuse "this checkout is not on dev/build. Fix: run it in the dev/build checkout (git switch dev/build there), then rerun."
[ -z "$(git status --porcelain --untracked-files=normal --ignored=no --ignore-submodules=none)" ] ||
  refuse "the dev/build checkout has uncommitted or untracked files, and a landing starts from a clean checkout. Fix: commit, stash or remove them, then rerun."
head="$(git rev-parse --verify --quiet "$1^{commit}")" ||
  refuse "'$1' is not a commit here. Fix: fetch the lane branch into this repo, then rerun."
local_tip="$(git rev-parse refs/heads/dev/build)"
git merge-base --is-ancestor "$local_tip" "$head" ||
  refuse "${head:0:12} does not descend from dev/build ${local_tip:0:12}, so this is not a fast-forward. Fix: in the lane, git merge dev/build, rerun scripts/verify/run-merge-gate.sh there, then rerun this."

# pre-push (checkPush) judges every commit since the remote dev/build together, on the tree that is pushed. So the
# tier is taken from there when the remote dev/build is behind the local one: a second landing before a push then
# needs a stamp that covers the first one too. This can ask for more than pre-push does (a local merge is judged on its
# own tree there), never less. Without a remote dev/build under it, the local tip is the base.
base="$local_tip"
remote="$(git rev-parse --verify --quiet refs/remotes/origin/dev/build || true)"
if [ -n "$remote" ] && git merge-base --is-ancestor "$remote" "$local_tip"; then base="$remote"; fi

# The judge is the committed scripts/verify of the local dev/build tip, written out raw (cat-file, no filters or
# attributes) to a temp folder. Files git does not track or does not see (untracked, ignored, assume-unchanged) can then
# not change what it loads: node resolves require("./diff-risk") to an extensionless diff-risk before diff-risk.js.
judge="$(mktemp -d)"
completed=false; trap 'exit_status=$?; rm -rf "$judge"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
while IFS= read -r -d '' entry; do
  meta="${entry%%$'\t'*}" rel="${entry#*$'\t'}"
  mkdir -p "$judge/$(dirname "$rel")"
  git cat-file blob "${meta##* }" >"$judge/$rel"
done < <(git ls-tree -r -z "$local_tip" -- scripts/verify)

plan="$(node "$judge/scripts/verify/merge-gate.js" --plan "$base" "$head")" ||
  refuse "merge-gate.js --plan ${base:0:12} ${head:0:12} failed (see above). Fix: repair the gate scripts on dev/build, then rerun."
gate="$(sed -n 's/^GATE=//p' <<<"$plan")"
tree="$(git rev-parse "$head^{tree}")"
# Only the tier tool's own empty TOKENS= line means a range that changes no file. A base with no tier tool prints no
# TOKENS= line at all (T3, full), and that needs a stamp, so a missing line must not read as empty.
empty=0; grep -qxF 'TOKENS=' <<<"$plan" && empty=1
node -e 'process.exit(require(process.argv[1]).gatePassed(process.cwd(), process.argv[2], process.argv[3], process.argv[4], process.argv[5] === "1") ? 0 : 1)' \
  "$judge/scripts/verify/merge-gate.js" "$gate" "$tree" "$base" "$empty" ||
  refuse "GATE=$gate (dev/build ${base:0:12}..${head:0:12}) needs a passed $gate gate on the exact tree of ${head:0:12}, and no refs/gates/<a kind that covers $gate>/${tree:0:12} exists. Fix: in the lane worktree at ${head:0:12}, run scripts/verify/run-merge-gate.sh --base ${base:0:12} (or, if it ran on another Mac with --push, scripts/verify/fetch-gate-stamps.sh here), then rerun; when ${base:0:12} is the remote dev/build, pushing dev/build first narrows the range."

# PARENTODO_LANDING=1 marks this as the landing: the reference-transaction hook refuses every other move of
# refs/heads/dev/build, and the branch policy of pre-commit and pre-merge-commit reads the same marker.
PARENTODO_LANDING=1 git merge --ff-only --quiet "$head"
echo "land-ff: dev/build is now ${head:0:12} (GATE=$gate, tree ${tree:0:12})"
completed=true
