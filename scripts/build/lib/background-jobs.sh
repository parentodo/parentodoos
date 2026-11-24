# Sourced by local-build.sh. Runs suites that need no simulator (rules, functions) and the replay pass beside the iOS
# work. Each job writes its output to its own log and its exit status to <log>.status when it ends. bg_check fails the
# build at the first job that ended badly; bg_wait waits for one job, bg_wait_all for every job. Uses log and FAIL_TAIL.

BG_LABELS=()
BG_PIDS=()
BG_LOGS=()

BG_STOP_SECONDS="${PARENTODO_BG_STOP_SECONDS:-10}"

# A run's long-lived processes (each pass's xcodebuild and watchdog) record their own pid in RUN_PID_DIR, so bg_stop_all
# finds them after the shell that started them has died: a TERM of the build's process group can miss a process that
# is being forked as it goes out, and that process then lives on as an orphan. bg_stop_all writes RUN_PID_DIR/stop
# before it reads the records, and run_record_self checks it after writing one, so a process that records itself too
# late for the stop sees the marker and exits.
RUN_PID_DIR=""
run_pid_dir() { [ -n "$RUN_PID_DIR" ] || RUN_PID_DIR="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-local-build-pids.XXXXXX")"; }

# Runs in the process itself, after run_pid_dir in the main shell. False when the run is stopping, or has already
# removed RUN_PID_DIR: the caller exits.
run_record_self() {
  local pid
  pid="$(exec sh -c 'echo $PPID')"
  : > "$RUN_PID_DIR/$pid" || return 1
  [ ! -e "$RUN_PID_DIR/stop" ]
}

# bg_start <label> <log> <command...>: the command runs in a subshell, so a shell function works too.
bg_start() {
  local label="$1" job_log="$2"
  shift 2
  run_pid_dir
  rm -f "$job_log.status"
  : > "$job_log"
  ( set +e; "$@"; echo "$?" > "$job_log.status" ) > "$job_log" 2>&1 < /dev/null &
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

# Sets RUN_PIDS to every process of this run that still runs: each child of this shell and each process recorded in
# RUN_PID_DIR, with their descendants. The Firebase emulators stay for cleanup_emulators. Call it in this shell, not in
# $(...): pgrep -P $$ there would list that subshell too.
_bg_scan() {
  local children="${TMPDIR:-/tmp}/parentodo-local-build-children.$$" emulator="" root record
  [ "${_EMU_I_STARTED:-}" != true ] || emulator="$(cat "${EMU_PID_FILE:-}" 2>/dev/null || true)"
  pgrep -P "$$" > "$children" 2>/dev/null || true
  RUN_PIDS=($(_bg_live $( {
    while read -r root; do [ "$root" = "$emulator" ] || _bg_tree "$root"; done < "$children"
    for record in ${RUN_PID_DIR:+"$RUN_PID_DIR"/[0-9]*}; do [ ! -e "$record" ] || _bg_tree "${record##*/}"; done
  } | awk '/^[0-9]+$/' | sort -un)))
  rm -f "$children"
}

# For the EXIT trap, on every exit path (a failure, a TERM or INT of the build or of its whole process group): stops
# every process of this run but the emulators, the foreground test pass included, and returns once they have all
# ended, KILLing what is left after BG_STOP_SECONDS. The caller releases the replay simulator after this, so no other
# lane leases it while the old xcodebuild still runs on it. The default stays under gate-runner.js's 15 s TERM grace,
# so the release and emulator cleanup run before it KILLs the build.
bg_stop_all() {
  local live end i
  [ -z "$RUN_PID_DIR" ] || : > "$RUN_PID_DIR/stop"
  _bg_scan
  if [ ${#RUN_PIDS[@]} -gt 0 ]; then
    kill -TERM "${RUN_PIDS[@]}" 2>/dev/null || true
    end=$((SECONDS + BG_STOP_SECONDS))
    while live="$(_bg_live "${RUN_PIDS[@]}")"; [ -n "$live" ] && [ "$SECONDS" -lt "$end" ]; do /bin/sleep 0.1; done
    if [ -n "$live" ]; then
      log "Processes of this run still running ${BG_STOP_SECONDS}s after TERM; killing $(echo $live)"
      kill -KILL $live 2>/dev/null || true
      for i in $(seq 1 20); do [ -n "$(_bg_live $live)" ] || break; /bin/sleep 0.1; done
    fi
  fi
  [ -z "$RUN_PID_DIR" ] || rm -rf "$RUN_PID_DIR"
}
