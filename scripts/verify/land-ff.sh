#!/bin/bash
# Fast-forwards dev/build to a lane head, once the merge gate its diff needs passed on the head's exact tree.
#   scripts/verify/land-ff.sh <head>
# Run it in the dev/build checkout. git runs no hook on a fast-forward, so this is its gate check: merge-gate.js
# --plan gives the tier of the range, merge-gate.js gatePassed looks for refs/gates/<that tier or a higher rank>/<tree
# of head>, and only then does git merge --ff-only run. Both come from the committed dev/build, never from the head
# being landed or from the checkout's files. Exit 1 on a refusal (dev/build unchanged), 2 on wrong usage.
set -euo pipefail

# Repo, global and system config can change what git lists, here and in the judge's git calls. These keys are pinned
# at command-line precedence, which outranks every config file and reaches the node children too.
export GIT_CONFIG_COUNT=5 \
  GIT_CONFIG_KEY_0=status.showUntrackedFiles GIT_CONFIG_VALUE_0=normal \
  GIT_CONFIG_KEY_1=diff.ignoreSubmodules GIT_CONFIG_VALUE_1=none \
  GIT_CONFIG_KEY_2=diff.relative GIT_CONFIG_VALUE_2=false \
  GIT_CONFIG_KEY_3=core.fsmonitor GIT_CONFIG_VALUE_3=false \
  GIT_CONFIG_KEY_4=core.untrackedCache GIT_CONFIG_VALUE_4=false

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
trap 'rm -rf "$judge"' EXIT
while IFS= read -r -d '' entry; do
  meta="${entry%%$'\t'*}" rel="${entry#*$'\t'}"
  mkdir -p "$judge/$(dirname "$rel")"
  git cat-file blob "${meta##* }" >"$judge/$rel"
done < <(git ls-tree -r -z "$local_tip" -- scripts/verify)

plan="$(node "$judge/scripts/verify/merge-gate.js" --plan "$base" "$head")" ||
  refuse "merge-gate.js --plan ${base:0:12} ${head:0:12} failed (see above). Fix: repair the gate scripts on dev/build, then rerun."
tier="$(sed -n 's/^TIER=//p' <<<"$plan")"
tree="$(git rev-parse "$head^{tree}")"
node -e 'process.exit(require(process.argv[1]).gatePassed(process.cwd(), process.argv[2], process.argv[3]) ? 0 : 1)' \
  "$judge/scripts/verify/merge-gate.js" "$tier" "$tree" ||
  refuse "TIER=$tier (dev/build ${base:0:12}..${head:0:12}) needs a passed $tier gate on the exact tree of ${head:0:12}, and no refs/gates/<$tier or higher>/${tree:0:12} exists. Fix: in the lane worktree at ${head:0:12}, run scripts/verify/run-merge-gate.sh --base ${base:0:12} (or, if it ran on another Mac with --push, git fetch origin 'refs/gates/*:refs/gates/*' here), then rerun; when ${base:0:12} is the remote dev/build, pushing dev/build first narrows the range."

git merge --ff-only --quiet "$head"
echo "land-ff: dev/build is now ${head:0:12} (TIER=$tier, tree ${tree:0:12})"
