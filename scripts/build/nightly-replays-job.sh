#!/bin/bash
# The scheduled nightly run (launchd: scripts/build/nightly-replays.plist, installed by install-nightly-replays.sh).
# It waits while a merge gate runs, pins dev/build to one commit, runs each suite of scripts/build/nightly-suites.txt in
# turn on that commit (one process group each, output in <out>/<id>.log), and stops the running suite when a gate starts.
# A red suite gets a GitHub issue (scripts/build/nightly-issue.js), or a comment on its open one.
# Writes one line to <build volume>/Work/lanes/nightly-replays/latest.txt (and appends it to history.txt):
#   <ISO date> PASS|FAIL|SKIPPED <commit> <seconds>s <what> log=<path>
# <what> is "<id> PASS|FAIL <seconds>s" per suite, joined by ", ". The night is PASS only when every suite passed.
# log= is the log of the first red suite, else <out>. FAIL is loud: scripts/verify/nightly-status.sh prints it in the next
# hook and the next gate. A failing issue command is reported (NIGHTLY-ISSUE on stderr) and changes no verdict.
# A gate is only absent when scripts/build/gate-running.sh exits 1; any other code means a gate runs or is unknown. The wait
# loop, the check between suites and the watch during a suite all follow that. A pid the lock names is always a gate.
# A gate that stops the night is SKIPPED, unless a suite was already red: then it is FAIL ("<id> stopped by a gate").
# The verdict line is written before the issue commands run. Exit: 0 PASS or SKIPPED, 1 FAIL.
#   PARENTODO_NIGHTLY_LATEST_DIR        where latest.txt goes
#   PARENTODO_NIGHTLY_POLL_SECONDS      gate wait poll (120)         PARENTODO_NIGHTLY_MAX_WAIT_SECONDS  give up waiting (21600)
#   PARENTODO_NIGHTLY_WATCH_SECONDS     gate poll during the run (30)  PARENTODO_NIGHTLY_KILL_GRACE_SECONDS  TERM to KILL (300)
#   PARENTODO_NIGHTLY_SUITES, PARENTODO_NIGHTLY_ISSUE_CMD, PARENTODO_NIGHTLY_GATE_CMD, PARENTODO_NIGHTLY_BRANCH,
#   PARENTODO_NIGHTLY_DIR  (tests)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/build-paths.sh"

BRANCH="${PARENTODO_NIGHTLY_BRANCH:-dev/build}"
GATE_CMD="${PARENTODO_NIGHTLY_GATE_CMD:-$SCRIPT_DIR/gate-running.sh}"
SUITES_FILE="${PARENTODO_NIGHTLY_SUITES:-$SCRIPT_DIR/nightly-suites.txt}"
if [ -n "${PARENTODO_NIGHTLY_ISSUE_CMD:-}" ]; then ISSUE_CMD=("$PARENTODO_NIGHTLY_ISSUE_CMD"); else ISSUE_CMD=(node "$SCRIPT_DIR/nightly-issue.js"); fi
POLL="${PARENTODO_NIGHTLY_POLL_SECONDS:-120}"  # bound-ok: poll interval of the gate wait, not a limit
MAX_WAIT="${PARENTODO_NIGHTLY_MAX_WAIT_SECONDS:-21600}"
WATCH="${PARENTODO_NIGHTLY_WATCH_SECONDS:-30}"  # bound-ok: poll interval of the gate watch during the run, not a limit
GRACE="${PARENTODO_NIGHTLY_KILL_GRACE_SECONDS:-300}"
LATEST_DIR="${PARENTODO_NIGHTLY_LATEST_DIR:-$(build_scratch_root Work/lanes/nightly-replays "$HOME/parentodo-nightly-replays/lanes")}"
OUT_DIR="${PARENTODO_NIGHTLY_DIR:-$(build_scratch_root Work/nightly-replays "$HOME/parentodo-nightly-replays")}"
STARTED=$(date +%s)
pid=""
completed=false; trap 'exit_status=$?; [ -z "$pid" ] || stop_suite; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

SHA=""
# record <PASS|FAIL|SKIPPED> <what> <log>: write latest.txt (atomically) and history.txt. The commit is the pinned one;
# before it is pinned (no run), the branch head now.
record() {
  local head="$SHA" line
  [ -n "$head" ] || head="$(git -C "$REPO_DIR" rev-parse --verify --quiet "$BRANCH^{commit}" || true)"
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

# suite_groups: the process groups of the running suite and of every process that descends from it (by ppid, one ps
# snapshot). A process that moved itself to a group of its own, as preflight's run_bounded does for node --test, is
# out of reach of a kill of the suite's group alone.
suite_groups() {
  ps -axo pid=,ppid=,pgid= | awk -v root="$pid" '
    { n++; id[n] = $1; parent[$1] = $2; group[$1] = $3 }
    END {
      mine[root] = 1
      do { grew = 0; for (i = 1; i <= n; i++) if (!mine[id[i]] && mine[parent[id[i]]]) { mine[id[i]] = 1; grew = 1 } } while (grew)
      for (i = 1; i <= n; i++) if (mine[id[i]] && group[id[i]] > 1 && !seen[group[id[i]]]++) print group[id[i]]
    }'  # early-exit-ok: awk reads all of ps before END
}

# groups_alive <pgid...>: true while a process of any of the groups lives; a zombie (the reaped-later leader) does not count.
groups_alive() {
  ps -axo pgid=,stat= | awk -v list="$*" 'BEGIN { split(list, g, " "); for (i in g) want[g[i]] = 1 } ($1 in want) && $2 !~ /^Z/ { found = 1 } END { exit !found }'  # early-exit-ok: awk exits in END, after it read all of ps
}

# stop_suite: the running suite and every process group under it end. TERM every group, give them the grace (nightly-replays.sh
# ends at once on TERM, while local-build.sh and buildslot still run their EXIT traps: slot, simulator and emulator
# release), then KILL what is left. The EXIT trap calls it too, so a TERM to the job orphans nothing.
stop_suite() {
  local groups g
  groups="$({ echo "$pid"; suite_groups; } | awk '!seen[$0]++')"  # early-exit-ok: awk reads all input
  for g in $groups; do kill -TERM -- "-$g" 2>/dev/null || true; done
  for _ in $(seq 1 $((GRACE * 10))); do groups_alive $groups || break; sleep 0.1; done
  for g in $groups; do kill -KILL -- "-$g" 2>/dev/null || true; done
  wait "$pid" 2>/dev/null || true
  pid=""
}

# in_suite <pid>: true when the process descends from the running suite. The harness sweep's script tests start fixture
# merge gates (detached, so in a process group of their own) that gate-running.sh lists like a gate of this Mac.
in_suite() {
  local p="$1"
  while [ -n "$p" ] && [ "$p" -gt 1 ]; do
    [ "$p" != "$pid" ] || return 0
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
  done
  return 1
}

# 0 when a gate runs or the answer is unknown, 1 only when no gate runs, anything else is unknown too. The answer of the
# lock is never second-guessed: a "lock" line is a gate even when its recorded pid has exited, because a process that
# inherited the lock fd keeps the lock after its holder is gone. Only a "ps" line can be the running suite's own fixture
# (a script test's merge gate) or a process that has exited since the listing; neither is a gate.
gate_code() {
  local rc=0 out kind gate
  out="$("$GATE_CMD" --source 2>/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] && [ -n "$pid" ] && [ -n "$out" ] || return "$rc"
  while read -r kind gate; do
    [ "$kind" = ps ] || return 0
    in_suite "$gate" && continue
    ! kill -0 "$gate" 2>/dev/null || return 0
  done <<<"$out"
  return 1
}

# The table: ids and commands, in run order. A bad row fails the night; no row is dropped.
ids=() cmds=()
bad_table() {
  record FAIL "nightly suites table $SUITES_FILE: $1" "$OUT_DIR"
  exit 1
}
[ -f "$SUITES_FILE" ] || bad_table "no such file"
while read -r id cmd extra || [ -n "$id" ]; do
  case "$id" in ""|"#"*) continue ;; esac
  [ -n "$cmd" ] && [ -z "$extra" ] || bad_table "the row '$id${cmd:+ $cmd}${extra:+ $extra}' is not '<id> <command>'"
  [[ "$id" =~ ^[a-z0-9-]+$ ]] || bad_table "the id '$id' is not [a-z0-9-]+"
  case " ${ids[*]:-} " in *" $id "*) bad_table "the id '$id' appears twice" ;; esac
  ids+=("$id") cmds+=("$cmd")
done < "$SUITES_FILE"
[ "${#ids[@]}" -gt 0 ] || bad_table "no suite row"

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

SHA="$(git -C "$REPO_DIR" rev-parse --verify --quiet "$BRANCH^{commit}")" || {
  record FAIL "no branch $BRANCH in $REPO_DIR" "$OUT_DIR"
  exit 1
}

mkdir -p "$OUT_DIR"
what="" first_red_log="" red_ids=()
# file_issues: one issue command per red suite, after the verdict line is written, so a hanging gh never stops the line.
file_issues() {
  local id issue_rc log
  for id in ${red_ids[@]+"${red_ids[@]}"}; do
    log="$OUT_DIR/$id.log" issue_rc=0
    "${ISSUE_CMD[@]}" --suite "$id" --sha "$SHA" --log "$log" || issue_rc=$?
    [ "$issue_rc" -eq 0 ] || echo "NIGHTLY-ISSUE: the issue command for suite $id failed (exit $issue_rc) at scripts/build/nightly-replays-job.sh. Fix: run it by hand: ${ISSUE_CMD[*]} --suite $id --sha $SHA --log $log" >&2
  done
}
# gate_stop <id> <during|before>: a gate runs, so no further suite runs. A night that already has a red suite stays FAIL.
gate_stop() {
  if [ -n "$first_red_log" ]; then
    record FAIL "$what, $1 stopped by a gate" "$first_red_log"
    file_issues
    completed=true; exit 1
  fi
  record SKIPPED "gate started, so the nightly run was stopped $2 $1" "$OUT_DIR"
  completed=true; exit 0
}
for i in "${!ids[@]}"; do
  id="${ids[$i]}" log="$OUT_DIR/${ids[$i]}.log"
  if [ "$i" -gt 0 ]; then
    rc=0
    gate_code || rc=$?
    [ "$rc" -eq 1 ] || gate_stop "$id" before
  fi
  suite_started=$(date +%s)
  # Its own process group (set -m), so a stop reaches the build and its children.
  set -m
  PARENTODO_NIGHTLY_BRANCH="$SHA" "$REPO_DIR/${cmds[$i]}" > "$log" 2>&1 &
  pid=$!
  set +m
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$WATCH"
    rc=0
    gate_code || rc=$?
    if [ "$rc" -ne 1 ] && kill -0 "$pid" 2>/dev/null; then
      stop_suite
      gate_stop "$id" during
    fi
  done
  rc=0
  wait "$pid" || rc=$?
  pid=""
  result=PASS
  if [ "$rc" -ne 0 ]; then
    result=FAIL
    [ -n "$first_red_log" ] || first_red_log="$log"
    red_ids+=("$id")
  fi
  what="${what:+$what, }$id $result $(($(date +%s) - suite_started))s"
done

if [ -z "$first_red_log" ]; then
  record PASS "$what" "$OUT_DIR"
  completed=true; exit 0
fi
record FAIL "$what" "$first_red_log"
file_issues
exit 1
