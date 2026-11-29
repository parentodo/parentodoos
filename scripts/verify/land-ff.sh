#!/bin/bash
# Fast-forwards dev/build to a lane head, once the merge gate its diff needs passed on the head's exact tree.
#   scripts/verify/land-ff.sh <head>
# Run it in the dev/build checkout. git runs no hook on a fast-forward, so this is its gate check: merge-gate.js
# --plan gives the tier of dev/build..<head>, merge-gate.js gatePassed looks for refs/gates/<that tier or a higher
# rank>/<tree of head>, and only then does git merge --ff-only run. Both come from this checkout's dev/build, never
# from the head being landed. Exit 1 on a refusal (dev/build unchanged), 2 on wrong usage.
set -euo pipefail

refuse() { echo "land-ff: $1" >&2; exit 1; }
[ $# -eq 1 ] || { echo "usage: scripts/verify/land-ff.sh <head>" >&2; exit 2; }

cd "$(git rev-parse --show-toplevel)"
[ "$(git symbolic-ref --quiet HEAD || true)" = refs/heads/dev/build ] ||
  refuse "this checkout is not on dev/build. Fix: run it in the dev/build checkout (git switch dev/build there), then rerun."
[ -z "$(git status --porcelain)" ] ||
  refuse "the dev/build checkout has uncommitted or untracked files, and the gate scripts are read from it. Fix: commit, stash or remove them, then rerun."
head="$(git rev-parse --verify --quiet "$1^{commit}")" ||
  refuse "'$1' is not a commit here. Fix: fetch the lane branch into this repo, then rerun."
base="$(git rev-parse refs/heads/dev/build)"
git merge-base --is-ancestor "$base" "$head" ||
  refuse "${head:0:12} does not descend from dev/build ${base:0:12}, so this is not a fast-forward. Fix: in the lane, git merge dev/build, rerun scripts/verify/run-merge-gate.sh there, then rerun this."

plan="$(node scripts/verify/merge-gate.js --plan "$base" "$head")" ||
  refuse "merge-gate.js --plan ${base:0:12} ${head:0:12} failed (see above). Fix: repair the gate scripts on dev/build, then rerun."
tier="$(sed -n 's/^TIER=//p' <<<"$plan")"
tree="$(git rev-parse "$head^{tree}")"
node -e 'process.exit(require(process.argv[1]).gatePassed(process.cwd(), process.argv[2], process.argv[3]) ? 0 : 1)' \
  "$PWD/scripts/verify/merge-gate.js" "$tier" "$tree" ||
  refuse "TIER=$tier needs a passed $tier gate on the exact tree of ${head:0:12}, and no refs/gates/<$tier or higher>/${tree:0:12} exists. Fix: in the lane worktree at ${head:0:12}, run scripts/verify/run-merge-gate.sh (or, if it ran on another Mac with --push, git fetch origin 'refs/gates/*:refs/gates/*' here), then rerun."

git merge --ff-only --quiet "$head"
echo "land-ff: dev/build is now ${head:0:12} (TIER=$tier, tree ${tree:0:12})"
