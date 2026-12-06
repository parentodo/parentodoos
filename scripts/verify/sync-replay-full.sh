#!/bin/bash
# Full tier of the Swift sync graph replay: FormalSyncGraphReplayTests with FORMAL_SYNC_GRAPH_REPLAY=1, all 6,564
# shards, split into parts (FORMAL_SYNC_REPLAY_PART=k/N) over the simulators of this Mac. About 6.2 h of shard time on
# the M4 (2026-11-25), so with three simulators a night on the iMac. The gate runs a seeded sample of the same type
# (scripts/build/replay-suites.txt); this is the run that covers every shard.
#
#   scripts/verify/sync-replay-full.sh [--parts N] [--workers W] [--out DIR]
#
# Run it in a clean worktree at the commit to test: it reads HEAD. Each worker takes one build slot through buildslot
# (its own simulator and derived data), builds once, then takes each part that no other worker has taken and that has
# no pass. Part k writes <out>/<head>/part-k-of-N.log: the lines "command:", "head:", "exit:", "seconds:" and
# "simulator:", then the run's output. A part passes when the test run exits 0 and its output has a SYNC-GRAPH-SWIFT
# shard line. The same command resumes: a part whose log says exit: 0 at this head does not run again. Each run adds
# one line to <out>/<head>/summary.txt. Worker logs: <out>/<head>/worker-<w>.log.
# Exit: 0 every part passed; 1 a part or a build failed; 2 the run could not start.
#
#   --parts N    parts (default 24, about 15 min of shards each on the M4)
#   --workers W  simulators to use (default 3)
#   --out DIR    log root (default <build volume>/Work/sync-replay-full, else ~/parentodo-sync-replay-full)
#   PARENTODO_SYNC_FULL_BUILDSLOT        the buildslot command (~/.local/bin/buildslot)
#   PARENTODO_SYNC_FULL_XCODEBUILD_TEST  the test driver (scripts/build/xcodebuild-test.sh of this worktree)
#   PARENTODO_SYNC_FULL_STALL_SECONDS    a part whose output stays the same this long is stopped as stalled (exit 124)
#                                        (default 3600; a part prints a line per shard, every few seconds). No other
#                                        time limit: a slow part that finishes is a pass (owner order 2026-11-26).
set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
SUITE=FormalSyncGraphReplayTests
SHARDS=6564
PLIST="parentodo-ios/Parentodo/Resources/GoogleService-Info.plist"

refuse() { echo "sync-replay-full: $1" >&2; exit 2; }

# passed <dir> <k> <parts> <head>: part k has a log that says exit: 0 at head.
passed() {
  local log="$1/part-$2-of-$3.log"
  [ -f "$log" ] && [ "$(sed -n 2p "$log")" = "head: $4" ] && [ "$(sed -n 3p "$log")" = "exit: 0" ]
}

# run_watched <log> <command>...: runs the command in its own process group with its output in log. When the log
# stops growing for PARENTODO_SYNC_FULL_STALL_SECONDS, the group is stopped and the exit is 124.
run_watched() {
  local log="$1" stall="${PARENTODO_SYNC_FULL_STALL_SECONDS:-3600}" pid size last quiet=0 status=0
  shift
  set -m
  "$@" > "$log" 2>&1 &
  pid=$!
  set +m
  last=-1
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1
    size="$(wc -c < "$log")"
    if [ "$size" = "$last" ]; then quiet=$((quiet + 1)); else quiet=0; last="$size"; fi
    if [ "$quiet" -ge "$stall" ]; then
      kill -TERM -- "-$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      echo "sync-replay-full: no new output for $stall s, so the part was stopped as stalled" >> "$log"
      return 124
    fi
  done
  wait "$pid" || status=$?
  return "$status"
}

# worker <dir> <parts> <head>: runs inside buildslot, which exports the slot's simulator and derived data.
worker() {
  local dir="$1" parts="$2" head="$3" driver="$PARENTODO_SYNC_FULL_XCODEBUILD_TEST" k dd sim log cmd started status
  dd="${XCODEBUILD_DERIVED_DATA_PATH:?buildslot sets XCODEBUILD_DERIVED_DATA_PATH}"
  source "$(dirname "$SCRIPT")/../build/lib/m4-simulator.sh"
  sim="$(m4_simulator sync-replay-full "${PARENTODO_SIMULATOR_ID:?buildslot sets PARENTODO_SIMULATOR_ID}")" || return 1
  echo "[worker] simulator $sim, derived data $dd, head $head"
  if ! "$driver" build -derivedDataPath "$dd" -destination "platform=iOS Simulator,id=$sim"; then
    echo "[worker] the build failed; this worker runs no part"
    return 1
  fi
  for ((k = 1; k <= parts; k++)); do
    passed "$dir" "$k" "$parts" "$head" && continue
    mkdir "$dir/claims/part-$k" 2>/dev/null || continue
    if [ "$(git rev-parse HEAD)" != "$head" ]; then
      echo "[worker] HEAD moved off $head; no more parts run here"
      return 1
    fi
    log="$dir/part-$k-of-$parts.log"
    cmd="TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=1 TEST_RUNNER_FORMAL_SYNC_REPLAY_PART=$k/$parts $driver test -derivedDataPath $dd -destination platform=iOS Simulator,id=$sim -only-testing:ParentodoTests/$SUITE"
    started=$(date +%s)
    status=0
    run_watched "$log.run" env TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=1 TEST_RUNNER_FORMAL_SYNC_REPLAY_PART="$k/$parts" "$driver" test \
      -derivedDataPath "$dd" -destination "platform=iOS Simulator,id=$sim" "-only-testing:ParentodoTests/$SUITE" || status=$?
    if [ "$status" -eq 0 ] && ! grep -E '^SYNC-GRAPH-SWIFT [A-Za-z]+ [0-9]+/[0-9]+ ' "$log.run" > /dev/null; then
      echo "sync-replay-full: no SYNC-GRAPH-SWIFT shard line in this output, so the part drove no shard; counted as a failure" >> "$log.run"
      status=1
    fi
    {
      printf 'command: %s\nhead: %s\nexit: %s\nseconds: %s\nsimulator: %s\n\n' "$cmd" "$head" "$status" "$(($(date +%s) - started))" "$sim"
      cat "$log.run"
    } > "$log.new"
    mv -f "$log.new" "$log"
    rm -f "$log.run"
    echo "[worker] part $k/$parts exit $status"
  done
}

if [ "${1:-}" = --worker ]; then
  shift
  worker "$@"
  exit
fi

parts=24
workers=3
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    --parts) parts="${2:-}"; shift 2 || refuse "--parts needs a number" ;;
    --workers) workers="${2:-}"; shift 2 || refuse "--workers needs a number" ;;
    --out) out="${2:-}"; shift 2 || refuse "--out needs a folder" ;;
    *) refuse "unknown argument $1 (usage: sync-replay-full.sh [--parts N] [--workers W] [--out DIR])" ;;
  esac
done
[[ "$parts" =~ ^[1-9][0-9]*$ ]] && [ "$parts" -le "$SHARDS" ] || refuse "--parts $parts: use 1 to $SHARDS"
[[ "$workers" =~ ^[1-9][0-9]*$ ]] || refuse "--workers $workers: use a number from 1"

repo="$(git rev-parse --show-toplevel 2>/dev/null)" || refuse "run it inside a worktree of the repo"
cd "$repo"
[ -z "$(git status --porcelain --untracked-files=no)" ] ||
  refuse "$repo has local changes; commit or stash them first, so that the logs describe HEAD"
head="$(git rev-parse HEAD)"
if [ -z "$out" ]; then
  source "$repo/scripts/build/build-paths.sh"
  out="$(build_scratch_root Work/sync-replay-full "$HOME/parentodo-sync-replay-full")"
fi
export PARENTODO_SYNC_FULL_XCODEBUILD_TEST="${PARENTODO_SYNC_FULL_XCODEBUILD_TEST:-$repo/scripts/build/xcodebuild-test.sh}"
buildslot="${PARENTODO_SYNC_FULL_BUILDSLOT:-$HOME/.local/bin/buildslot}"
dir="$out/$head"
mkdir -p "$dir"

# One run per head at a time: two would take the same parts.
if ! mkdir "$dir/lock" 2>/dev/null; then
  holder="$(cat "$dir/lock/pid" 2>/dev/null || true)"
  if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then refuse "another run (pid $holder) works on $dir"; fi
  rm -rf "$dir/lock"
  mkdir "$dir/lock"
fi
echo "$$" > "$dir/lock/pid"
completed=false; trap 'exit_status=$?; rm -rf "$dir/lock" "$dir/claims"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
rm -rf "$dir/claims"
mkdir "$dir/claims"

if [ ! -d parentodo-ios/Parentodo.xcodeproj ]; then
  (cd parentodo-ios && xcodegen generate) || refuse "xcodegen generate failed in $repo/parentodo-ios"
fi
if [ ! -f "$PLIST" ]; then
  primary="$(dirname "$(cd "$(git rev-parse --git-common-dir)" && pwd -P)")"
  if [ -f "$primary/$PLIST" ]; then cp "$primary/$PLIST" "$PLIST"; else echo "sync-replay-full: no $PLIST here or in $primary; the build may fail" >&2; fi
fi

todo=0
for ((k = 1; k <= parts; k++)); do passed "$dir" "$k" "$parts" "$head" || todo=$((todo + 1)); done
[ "$workers" -le "$todo" ] || workers="$todo"
echo "sync-replay-full: $todo of $parts parts to run at $head on $workers simulators (logs: $dir)"
pids=()
for ((w = 1; w <= workers; w++)); do
  "$buildslot" bash "$SCRIPT" --worker "$dir" "$parts" "$head" > "$dir/worker-$w.log" 2>&1 &
  pids+=("$!")
done
for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid" || true; done

done_count=0
failed=""
for ((k = 1; k <= parts; k++)); do
  if passed "$dir" "$k" "$parts" "$head"; then done_count=$((done_count + 1)); else failed="$failed $k"; fi
done
line="$(date '+%Y-%m-%dT%H:%M:%S') sync-replay-full: $done_count of $parts parts passed at $head"
[ -z "$failed" ] || line="$line; not passed:$failed (see part-<k>-of-$parts.log and worker-<w>.log in $dir)"
printf '%s\n' "$line" >> "$dir/summary.txt"
echo "$line"
[ -z "$failed" ]
completed=true
