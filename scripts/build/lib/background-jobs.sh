# Sourced by local-build.sh. Runs suites that need no simulator (rules, functions) and the replay pass beside the iOS
# work. Each job writes its output to its own log and its exit status to <log>.status when it ends. bg_check fails the
# build at the first job that ended badly; bg_wait waits for one job, bg_wait_all for every job. Uses log and FAIL_TAIL.

BG_LABELS=()
BG_PIDS=()
BG_LOGS=()

BG_STOP_SECONDS="${PARENTODO_BG_STOP_SECONDS:-10}"

# bg_start <label> <log> <command...>: the command runs in a subshell, so a shell function works too. The job may write
# the pid of its long-lived child (run_test_pass: xcodebuild) to $BG_JOB_PID_FILE, so bg_stop_all still finds that
# child once a TERM of the whole build's process group has ended the job's shell and orphaned it.
bg_start() {
  local label="$1" job_log="$2"
  shift 2
  rm -f "$job_log.status" "$job_log.pid"
  : > "$job_log"
  ( set +e; BG_JOB_PID_FILE="$job_log.pid"; "$@"; echo "$?" > "$job_log.status" ) > "$job_log" 2>&1 < /dev/null &
  BG_LABELS+=("$label")
  BG_PIDS+=("$!")
  BG_LOGS+=("$job_log")
  log "Started $label in the background (log: $job_log)"
}

# Reaps job $1 once it has ended (or, with $2 = wait, after waiting for it). A failure exits the build with the log tail.
_bg_reap() {
  local i="$1" how="$2" status pid="${BG_PIDS[$1]}"
  [ -n "$pid" ] || return 0
  if [ "$how" = wait ]; then
    wait "$pid" 2>/dev/null || true
  elif [ ! -f "${BG_LOGS[$i]}.status" ]; then
    return 0
  else
    wait "$pid" 2>/dev/null || true
  fi
  BG_PIDS[i]=""
  status="$(cat "${BG_LOGS[$i]}.status" 2>/dev/null || echo 1)"
  if [ "$status" = 0 ]; then
    log "${BG_LABELS[$i]} passed (log: ${BG_LOGS[$i]})"
    return 0
  fi
  log "ERROR: ${BG_LABELS[$i]} FAILED (exit $status); last $FAIL_TAIL lines of ${BG_LOGS[$i]}:" >&2
  tail -"$FAIL_TAIL" "${BG_LOGS[$i]}" >&2
  exit 1
}

bg_check() {
  local i
  [ ${#BG_PIDS[@]} -gt 0 ] || return 0
  for i in "${!BG_PIDS[@]}"; do _bg_reap "$i" peek; done
}

bg_wait() {
  local i
  [ ${#BG_PIDS[@]} -gt 0 ] || return 0
  for i in "${!BG_LABELS[@]}"; do
    [ "${BG_LABELS[$i]}" != "$1" ] || _bg_reap "$i" wait
  done
}

bg_wait_all() {
  local i
  [ ${#BG_PIDS[@]} -gt 0 ] || return 0
  for i in "${!BG_PIDS[@]}"; do _bg_reap "$i" wait; done
}

_bg_tree() {
  local child
  echo "$1"
  for child in $(pgrep -P "$1" 2>/dev/null || true); do _bg_tree "$child"; done
}

# Prints the pids that still run. An ended job this shell has not reaped is a zombie, which kill -0 counts as alive.
_bg_live() {
  local pid
  for pid in "$@"; do
    case "$(ps -o stat= -p "$pid" 2>/dev/null)" in ""|Z*) ;; *) echo "$pid" ;; esac
  done
}

# For the EXIT trap: TERMs every job still running, with its children (xcodebuild, firebase emulators:exec), and
# returns once they have all ended, KILLing what is left after BG_STOP_SECONDS. The caller releases the replay
# simulator after this, so no other lane leases it while the old xcodebuild still runs on it. The default stays under
# gate-runner.js's 15 s TERM grace, so the release and emulator cleanup run before it KILLs the build.
bg_stop_all() {
  local i pids=() live end
  [ ${#BG_PIDS[@]} -gt 0 ] || return 0
  # One TERM per process: the recorded child is also in its job's tree while that job's shell lives.
  pids=($(for i in "${!BG_PIDS[@]}"; do
    [ -n "${BG_PIDS[$i]}" ] || continue
    _bg_tree "${BG_PIDS[$i]}"
    _bg_tree "$(cat "${BG_LOGS[$i]}.pid" 2>/dev/null || true)"
  done | awk '/^[0-9]+$/' | sort -un))
  [ ${#pids[@]} -gt 0 ] || return 0
  kill -TERM "${pids[@]}" 2>/dev/null || true
  end=$((SECONDS + BG_STOP_SECONDS))
  while live="$(_bg_live "${pids[@]}")"; [ -n "$live" ] && [ "$SECONDS" -lt "$end" ]; do /bin/sleep 0.1; done
  [ -n "$live" ] || return 0
  log "Background jobs still running ${BG_STOP_SECONDS}s after TERM; killing $(echo $live)"
  kill -KILL $live 2>/dev/null || true
  for i in $(seq 1 20); do [ -n "$(_bg_live $live)" ] || return 0; /bin/sleep 0.1; done
}
