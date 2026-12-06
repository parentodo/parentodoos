#!/bin/bash
# Nightly replays: runs every replay suite of scripts/build/replay-suites.txt with the replay cache off, at each row's
# full tier (nightly-env, nightly-part), on the head of dev/build. Lane builds skip a replay suite while the files of
# its row match a recorded pass, and the merge gate runs each row it loads at the gate tier only; this run is the check
# that covers every row at its full tier and does not depend on those rows being complete.
#
#   scripts/verify/nightly-replays.sh
#
# It works in a worktree of its own (created on the first run, moved to the new head on later runs) and never in
# another worktree. The build runs through buildslot, so it takes a free simulator like any lane and its replay runs
# spread over the other free ones. Each pass is recorded in the replay cache, so lanes whose inputs equal dev/build's
# start with a hit.
#
# Writes <out>/<time>.log and one line to <out>/last-result.txt (appended to <out>/results.txt):
#   <time> PASS|FAIL <commit> <seconds>s <what happened> log=<path>
# Exit: 0 every replay suite and both calendar oracles passed; 1 a suite, the build or an oracle failed; 2 the run could
# not start.
#
#   PARENTODO_NIGHTLY_BRANCH     branch to test (dev/build); the local ref, nothing is fetched
#   PARENTODO_NIGHTLY_WORKTREE   the worktree (<worktree root>/nightly-replays)
#   PARENTODO_NIGHTLY_DIR        <out> (<build volume>/Work/nightly-replays, else ~/parentodo-nightly-replays)
#   PARENTODO_NIGHTLY_BUILDSLOT  the buildslot command (~/.local/bin/buildslot)
#   PARENTODO_NIGHTLY_ORACLE_CMD the shell that runs each calendar oracle command as <shell> -c <command>, in the
#                                worktree (bash)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/../build/build-paths.sh"

BRANCH="${PARENTODO_NIGHTLY_BRANCH:-dev/build}"
WORKTREE="${PARENTODO_NIGHTLY_WORKTREE:-$(worktree_root)/nightly-replays}"
OUT_DIR="${PARENTODO_NIGHTLY_DIR:-$(build_scratch_root Work/nightly-replays "$HOME/parentodo-nightly-replays")}"
BUILDSLOT="${PARENTODO_NIGHTLY_BUILDSLOT:-$HOME/.local/bin/buildslot}"
MIN_FREE_KB=$((10 * 1024 * 1024))
PLIST="parentodo-ios/Parentodo/Resources/GoogleService-Info.plist"

mkdir -p "$OUT_DIR"
STARTED=$(date +%s)
LOG="$OUT_DIR/$(date '+%Y%m%d-%H%M%S').log"
HEAD_SHA="-"
: > "$LOG"

say() { echo "[nightly-replays] $(date '+%H:%M:%S') $1" | tee -a "$LOG"; }

# finish <exit code> <PASS|FAIL> <what happened>
finish() {
  local line
  line="$(date '+%Y-%m-%dT%H:%M:%S') $2 $HEAD_SHA $(($(date +%s) - STARTED))s $3 log=$LOG"
  printf '%s\n' "$line" > "$OUT_DIR/last-result.txt.$$" && mv -f "$OUT_DIR/last-result.txt.$$" "$OUT_DIR/last-result.txt"
  printf '%s\n' "$line" >> "$OUT_DIR/results.txt"
  say "$line"
  completed=true; exit "$1"
}

# One nightly run at a time: a second one would move the worktree under the first.
LOCK="$OUT_DIR/lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
    finish 2 FAIL "another nightly run (pid $holder) is still running"
  fi
  rm -rf "$LOCK"
  mkdir "$LOCK"
fi
echo "$$" > "$LOCK/pid"
completed=false; trap 'exit_status=$?; rm -rf "$LOCK"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

git_common_dir() { (cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P); }

HEAD_SHA="$(git -C "$REPO_DIR" rev-parse --verify --quiet "$BRANCH^{commit}")" || {
  HEAD_SHA="-"
  finish 2 FAIL "no branch $BRANCH in $REPO_DIR"
}

if [ -e "$WORKTREE" ]; then
  if [ "$(git_common_dir "$WORKTREE" 2>/dev/null || true)" != "$(git_common_dir "$REPO_DIR")" ]; then
    finish 2 FAIL "$WORKTREE exists and is not a worktree of this repository; nothing was changed"
  fi
  if branch="$(git -C "$WORKTREE" symbolic-ref -q --short HEAD)"; then
    finish 2 FAIL "$WORKTREE is on branch $branch, so it is a lane's worktree, not the nightly one; nothing was changed"
  fi
  if [ -n "$(git -C "$WORKTREE" status --porcelain)" ]; then
    finish 2 FAIL "$WORKTREE has local changes; nothing was changed"
  fi
  git -C "$WORKTREE" checkout --quiet --detach "$HEAD_SHA" >> "$LOG" 2>&1 || finish 2 FAIL "could not move $WORKTREE to $HEAD_SHA"
  say "Moved $WORKTREE to $BRANCH ($HEAD_SHA)"
else
  git -C "$REPO_DIR" worktree add --quiet --detach "$WORKTREE" "$HEAD_SHA" >> "$LOG" 2>&1 || finish 2 FAIL "could not create $WORKTREE"
  say "Created $WORKTREE at $BRANCH ($HEAD_SHA)"
fi

# The plist is gitignored, so a new worktree has none; local-build refuses to build without it.
if [ ! -f "$WORKTREE/$PLIST" ]; then
  primary="$(dirname "$(git_common_dir "$REPO_DIR")")"
  [ -f "$primary/$PLIST" ] || finish 2 FAIL "$PLIST is missing in $WORKTREE and in the primary checkout $primary"
  mkdir -p "$(dirname "$WORKTREE/$PLIST")" && cp "$primary/$PLIST" "$WORKTREE/$PLIST" || finish 2 FAIL "could not copy $PLIST into $WORKTREE"
fi

free_kb="$(df -k / | awk 'NR == 2 { print $4 }')"
[ "${free_kb:-0}" -ge "$MIN_FREE_KB" ] || finish 2 FAIL "only $((${free_kb:-0} / 1024 / 1024)) GB free on /; a build needs 10 GB"

say "Running every replay suite with the cache off (log: $LOG)"
rc=0
(
  cd "$WORKTREE"
  PARENTODO_REPLAY_TIER=nightly PARENTODO_REPLAY_NO_CACHE=1 PARENTODO_REPLAY_ONLY=1 \
    "$BUILDSLOT" scripts/build/local-build.sh --phase unit
) >> "$LOG" 2>&1 || rc=$?

[ "$rc" -eq 0 ] || finish 1 FAIL "local-build exit $rc"
# local-build's own count (lib/replay-pass.sh). Exit 0 with a suite that did not run is not a nightly pass.
summary="$(grep -oE 'Replay runs passed: [0-9]+ run, [0-9]+ not run' "$LOG" | tail -1 || true)"
case "$summary" in
  "Replay runs passed: 0 run, "*|"") finish 1 FAIL "local-build exit 0, but no replay suite ran (${summary:-no replay summary in the log})" ;;
  *", 0 not run") ;;
  *) finish 1 FAIL "local-build exit 0, but a replay suite was not run ($summary)" ;;
esac

oracle() {
  say "Running $1"
  local rc=0
  (cd "$WORKTREE" && "${PARENTODO_NIGHTLY_ORACLE_CMD:-bash}" -c "$2") >> "$LOG" 2>&1 || rc=$?
  [ "$rc" -eq 0 ] || finish 1 FAIL "$summary, but $1 failed (exit $rc)"
}
oracle "calendar oracle tier B" "node functions/test/calendar-oracle/tier-b.js"
oracle "calendar-oracle.py --check" "python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check"
finish 0 PASS "$summary; calendar oracle tier B and calendar-oracle.py --check passed"
