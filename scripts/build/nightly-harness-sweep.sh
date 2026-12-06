#!/bin/bash
# The nightly safety net for changes that run no merge gate: every repo check and every script test, with no stamp
# skipping anything, on one commit in a worktree of its own.
#
#   scripts/build/nightly-harness-sweep.sh
#
# Runs, both even when the first fails:
#   PARENTODO_GATE_NO_CACHE=1 scripts/verify/run-checks.sh --all
#   PARENTODO_HARNESS_GATE=1 scripts/verify/preflight-doctor.sh --script-tests   (exit 0 or 1 passes: 1 = fixes applied)
# The worktree is <worktree root>/nightly-harness-sweep, detached at the commit. It is created fresh and removed at the
# end. A leftover detached worktree of this repository is replaced; any other path there is refused.
# Exit: 0 both passed, 1 one failed, 2 the run could not start.
#   PARENTODO_NIGHTLY_BRANCH          branch or commit to test (dev/build); the local ref, nothing is fetched
#   PARENTODO_NIGHTLY_SWEEP_WORKTREE  the worktree
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/build-paths.sh"

BRANCH="${PARENTODO_NIGHTLY_BRANCH:-dev/build}"
WORKTREE="${PARENTODO_NIGHTLY_SWEEP_WORKTREE:-$(worktree_root)/nightly-harness-sweep}"

say() { echo "[nightly-harness-sweep] $(date '+%H:%M:%S') $1"; }
refuse() { say "$1"; exit 2; }

git_common_dir() { (cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P); }

SHA="$(git -C "$REPO_DIR" rev-parse --verify --quiet "$BRANCH^{commit}")" || refuse "no commit $BRANCH in $REPO_DIR"

if [ -e "$WORKTREE" ]; then
  if [ "$(git_common_dir "$WORKTREE" 2>/dev/null || true)" != "$(git_common_dir "$REPO_DIR")" ] \
    || [ "$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null || true)" != "$(cd "$WORKTREE" && pwd -P)" ] \
    || git -C "$WORKTREE" symbolic-ref -q HEAD >/dev/null; then
    refuse "$WORKTREE is not a detached worktree of this repository; nothing was changed"
  fi
  git -C "$REPO_DIR" worktree remove --force "$WORKTREE"
fi
# --force: the path was just checked absent on disk, but git may still list it from a deleted run (a path gone with its volume).
git -C "$REPO_DIR" worktree add --quiet --force --detach "$WORKTREE" "$SHA"
# run-checks.sh keeps a snapshot worktree in the worktree's git dir; removing only the outer one leaves git a stale entry.
remove_worktree() {
  local snapshot
  snapshot="$(git -C "$WORKTREE" rev-parse --absolute-git-dir)/parentodo-check-snapshot"
  [ ! -e "$snapshot" ] || git -C "$REPO_DIR" worktree remove --force "$snapshot"
  git -C "$REPO_DIR" worktree remove --force "$WORKTREE"
}
completed=false; trap 'exit_status=$?; remove_worktree || exit_status=1; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
say "Testing $BRANCH ($SHA) in $WORKTREE"

failed=0
# sweep <name shown> <highest exit code that passes> <env assignment> <command...>
sweep() {
  local shown="$1" highest_pass="$2" setting="$3" started rc=0 result=PASS
  shift 3
  started=$(date +%s)
  (cd "$WORKTREE" && env "$setting" "$@") || rc=$?
  [ "$rc" -le "$highest_pass" ] || { result=FAIL; failed=1; }
  say "$shown: $result (exit $rc, $(($(date +%s) - started))s)"
}
sweep "run-checks.sh --all" 0 PARENTODO_GATE_NO_CACHE=1 scripts/verify/run-checks.sh --all
sweep "preflight-doctor.sh --script-tests" 1 PARENTODO_HARNESS_GATE=1 scripts/verify/preflight-doctor.sh --script-tests
completed=true; exit "$failed"
