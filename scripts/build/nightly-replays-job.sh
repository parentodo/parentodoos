#!/bin/bash
# The scheduled nightly replay run (launchd: scripts/build/nightly-replays.plist, installed by install-nightly-replays.sh).
# It waits while a merge gate runs, runs scripts/verify/nightly-replays.sh, and stops that run when a gate starts.
# Writes one line to <build volume>/Work/lanes/nightly-replays/latest.txt (and appends it to history.txt):
#   <ISO date> PASS|FAIL|SKIPPED <dev/build head> <seconds>s <what> log=<path>
# FAIL is loud: scripts/verify/nightly-status.sh prints it in the next hook and the next gate.
# A gate is only absent when scripts/build/gate-running.sh exits 1; any other code means a gate runs or is unknown.
# Exit: 0 PASS or SKIPPED, 1 FAIL.
#   PARENTODO_NIGHTLY_LATEST_DIR        where latest.txt goes
#   PARENTODO_NIGHTLY_POLL_SECONDS      gate wait poll (120)         PARENTODO_NIGHTLY_MAX_WAIT_SECONDS  give up waiting (21600)
#   PARENTODO_NIGHTLY_WATCH_SECONDS     gate poll during the run (30)  PARENTODO_NIGHTLY_KILL_GRACE_SECONDS  TERM to KILL (300)
#   PARENTODO_NIGHTLY_GATE_CMD, PARENTODO_NIGHTLY_CMD, PARENTODO_NIGHTLY_BRANCH, PARENTODO_NIGHTLY_DIR  (tests)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/build-paths.sh"

BRANCH="${PARENTODO_NIGHTLY_BRANCH:-dev/build}"
GATE_CMD="${PARENTODO_NIGHTLY_GATE_CMD:-$SCRIPT_DIR/gate-running.sh}"
NIGHTLY_CMD="${PARENTODO_NIGHTLY_CMD:-$REPO_DIR/scripts/verify/nightly-replays.sh}"
POLL="${PARENTODO_NIGHTLY_POLL_SECONDS:-120}"  # bound-ok: poll interval of the gate wait, not a limit
MAX_WAIT="${PARENTODO_NIGHTLY_MAX_WAIT_SECONDS:-21600}"
WATCH="${PARENTODO_NIGHTLY_WATCH_SECONDS:-30}"  # bound-ok: poll interval of the gate watch during the run, not a limit
GRACE="${PARENTODO_NIGHTLY_KILL_GRACE_SECONDS:-300}"
LATEST_DIR="${PARENTODO_NIGHTLY_LATEST_DIR:-$(build_scratch_root Work/lanes/nightly-replays "$HOME/parentodo-nightly-replays/lanes")}"
OUT_DIR="${PARENTODO_NIGHTLY_DIR:-$(build_scratch_root Work/nightly-replays "$HOME/parentodo-nightly-replays")}"
STARTED=$(date +%s)
MARK="$(mktemp "${TMPDIR:-/tmp}/nightly-job.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -f "$MARK"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

# record <PASS|FAIL|SKIPPED> <what> <log> [<commit>]: write latest.txt (atomically) and history.txt. The commit is the one
# nightly-replays.sh tested; without it (no run), the branch head now.
record() {
  local head="${4:-}" line
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || head="$(git -C "$REPO_DIR" rev-parse --verify --quiet "$BRANCH^{commit}" || true)"
  [ -n "$head" ] || head="0000000000000000000000000000000000000000"
  line="$(date '+%Y-%m-%dT%H:%M:%S') $1 $head $(($(date +%s) - STARTED))s $2 log=$3"
  mkdir -p "$LATEST_DIR"
  printf '%s\n' "$line" > "$LATEST_DIR/latest.txt.$$" && mv -f "$LATEST_DIR/latest.txt.$$" "$LATEST_DIR/latest.txt"
  printf '%s\n' "$line" >> "$LATEST_DIR/history.txt"
  # last-verdict.txt: only a night that ran (PASS or FAIL). nightly-status.sh reads RED and STALE from it, so a skipped
  # night can neither hide a FAIL nor look like a fresh run.
  case "$1" in
    PASS|FAIL) printf '%s\n' "$line" > "$LATEST_DIR/last-verdict.txt.$$" && mv -f "$LATEST_DIR/last-verdict.txt.$$" "$LATEST_DIR/last-verdict.txt" ;;
  esac
  echo "[nightly-job] $line"
}

# group_alive <pgid>: true while a process of the group lives; a zombie (the reaped-later leader) does not count.
group_alive() {
  ps -axo pgid=,stat= | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { found = 1 } END { exit !found }'  # early-exit-ok: awk exits in END, after it read all of ps
}

# 0 when a gate runs or the answer is unknown, 1 only when no gate runs.
gate_code() {
  local rc=0
  "$GATE_CMD" >/dev/null 2>&1 || rc=$?
  return "$rc"
}

while :; do
  rc=0
  gate_code || rc=$?
  [ "$rc" -ne 1 ] || break
  if [ $(($(date +%s) - STARTED)) -ge "$MAX_WAIT" ]; then
    record SKIPPED "a gate ran or its state was unknown (gate-running exit $rc) for the whole wait of ${MAX_WAIT}s" "$OUT_DIR"
    completed=true; exit 0
  fi
  sleep "$POLL"
done

# Its own process group (set -m), so a stop reaches the build and its children.
mkdir -p "$OUT_DIR"
set -m
"$NIGHTLY_CMD" >> "$OUT_DIR/job.log" 2>&1 &
pid=$!
set +m
completed=false; trap 'exit_status=$?; kill -TERM -- "-$pid" 2>/dev/null || true; rm -f "$MARK"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

while kill -0 "$pid" 2>/dev/null; do
  sleep "$WATCH"
  rc=0
  gate_code || rc=$?
  if [ "$rc" -eq 0 ] && kill -0 "$pid" 2>/dev/null; then
    kill -TERM -- "-$pid" 2>/dev/null || true
    # The grace is for the whole group: nightly-replays.sh ends at once on TERM, while local-build.sh and buildslot still
    # run their EXIT traps (slot, simulator and emulator release). KILL only what is left after it.
    for _ in $(seq 1 $((GRACE * 10))); do group_alive "$pid" || break; sleep 0.1; done
    kill -KILL -- "-$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    record SKIPPED "gate started, so the nightly run was stopped" "$OUT_DIR/job.log"
    completed=true; exit 0
  fi
done
rc=0
wait "$pid" || rc=$?

what="nightly-replays exit $rc"
log="$OUT_DIR/job.log"
tested=""
result="$OUT_DIR/last-result.txt"
if [ -f "$result" ] && [ ! "$MARK" -nt "$result" ]; then
  line=""
  read -r line < "$result" || true
  rest="${line#* * * * }"
  read -r _ _ tested _ <<< "$line" || true
  if [ "$rest" != "$line" ] && [ "${rest##* log=}" != "$rest" ]; then
    what="${rest% log=*}"
    log="${rest##* log=}"
  fi
fi
if [ "$rc" -eq 0 ]; then
  record PASS "$what" "$log" "$tested"
  completed=true; exit 0
fi
record FAIL "$what" "$log" "$tested"
exit 1
