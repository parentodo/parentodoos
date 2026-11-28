# Sourced by local-build.sh. Runs suites that need no simulator (rules, functions) and the replay pass beside the iOS
# work. Each job writes its output to its own log and its exit status to <log>.status when it ends. bg_check fails the
# build at the first job that ended badly; bg_wait waits for one job, bg_wait_all for every job. Uses log and FAIL_TAIL.

BG_LABELS=()
BG_PIDS=()
BG_LOGS=()

BG_STOP_SECONDS="${PARENTODO_BG_STOP_SECONDS:-60}" # bound-ok: kill grace after TERM, limits no work; gate-runner.js KILL_GRACE_MS covers it
# After the KILL, how long bg_stop_all waits for the killed processes to end.
BG_KILL_REAP_SECONDS=2

# A run's long-lived processes (each pass's xcodebuild and watchdog) record their own pid in RUN_PID_DIR, so bg_stop_all
# finds them after the shell that started them has died: a TERM of the build's process group can miss a process that
# is being forked as it goes out, and that process then lives on as an orphan. bg_stop_all writes RUN_PID_DIR/stop
# before it reads the records, and run_record_self checks it after writing one, so a process that records itself too
# late for the stop sees the marker and exits.
RUN_PID_DIR=""
run_pid_dir() { [ -n "$RUN_PID_DIR" ] || RUN_PID_DIR="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-local-build-pids.XXXXXX")"; }

# Runs in the process itself, after run_pid_dir in the main shell. False when the run is stopping, or has already
# removed RUN_PID_DIR: the caller exits. The optional role (for example "unit-stall") is the record's content, so a
# test or a person finds a given watchdog from its record instead of from the shape of the process tree.
run_record_self() {
  local pid
  pid="$(exec sh -c 'echo $PPID')"
  printf '%s\n' "${1:-}" > "$RUN_PID_DIR/$pid" || return 1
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

# Prints the pids of its arguments that still run, from one ps. An ended job this shell has not reaped is a zombie, which
# kill -0 counts as alive.
_bg_live() {
  [ $# -gt 0 ] || return 0
  ps -o pid=,stat= -p "$(IFS=,; echo "$*")" 2>/dev/null | awk '$2 !~ /^Z/ { print $1 }'
}

# Sets RUN_PIDS to every process of this run that still runs: each child of this shell and each process recorded in
# RUN_PID_DIR, with their descendants. The Firebase emulators stay for cleanup_emulators. One ps reads the process
# table: a pgrep and a ps per process took 16.6 s under load. Call it in this shell, not in $(...): that subshell would
# be a child of $$ in the table. The ps runs in the background so that its own pid, a child of $$ too, is known.
_bg_scan() {
  local table="${TMPDIR:-/tmp}/parentodo-local-build-ps.$$" emulator="" records="" record reader
  [ "${_EMU_I_STARTED:-}" != true ] || emulator="$(cat "${EMU_PID_FILE:-}" 2>/dev/null || true)"
  for record in ${RUN_PID_DIR:+"$RUN_PID_DIR"/[0-9]*}; do [ ! -e "$record" ] || records="$records ${record##*/}"; done
  ps -axo pid=,ppid=,stat= > "$table" 2>/dev/null &
  reader=$!
  wait "$reader" 2>/dev/null || true
  RUN_PIDS=($(awk -v self="$$" -v skip="$emulator $reader" -v records="$records" '
    { kids[$2] = kids[$2] " " $1; stat[$1] = $3 }
    function walk(pid,   n, i, c) {
      if (pid in seen) return
      seen[pid] = 1
      if ((pid in stat) && stat[pid] !~ /^Z/) print pid
      n = split(kids[pid], c, " ")
      for (i = 1; i <= n; i++) walk(c[i])
    }
    END {
      n = split(skip, s, " ")
      for (i = 1; i <= n; i++) skipped[s[i]] = 1
      n = split(kids[self], c, " ")
      for (i = 1; i <= n; i++) if (!(c[i] in skipped)) walk(c[i])
      n = split(records, r, " ")
      for (i = 1; i <= n; i++) walk(r[i])
    }' "$table" | sort -un))
  rm -f "$table"
}

# For the EXIT trap, on every exit path (a failure, a TERM or INT of the build or of its whole process group): stops
# every process of this run but the emulators, the foreground test pass included, and returns once they have all
# ended. What still runs BG_STOP_SECONDS after the call, the scan included, is KILLed and gets BG_KILL_REAP_SECONDS to
# go. The caller releases the replay simulator after this, so no other lane leases it while the old xcodebuild still
# runs on it. gate-runner.js's KILL_GRACE_MS covers this stop, the release and the emulator stop
# (background-jobs.test.js checks the sum), so they all run before it KILLs the build.
bg_stop_all() {
  local live="" end=$((SECONDS + BG_STOP_SECONDS))
  [ -z "$RUN_PID_DIR" ] || : > "$RUN_PID_DIR/stop"
  _bg_scan
  if [ ${#RUN_PIDS[@]} -gt 0 ]; then
    kill -TERM "${RUN_PIDS[@]}" 2>/dev/null || true
    while live="$(_bg_live "${RUN_PIDS[@]}")"; [ -n "$live" ] && [ "$SECONDS" -lt "$end" ]; do /bin/sleep 0.1; done
    if [ -n "$live" ]; then
      log "Processes of this run still running ${BG_STOP_SECONDS}s after TERM; killing $(echo $live)"
      kill -KILL $live 2>/dev/null || true
      end=$((SECONDS + BG_KILL_REAP_SECONDS))
      while [ -n "$(_bg_live $live)" ] && [ "$SECONDS" -lt "$end" ]; do /bin/sleep 0.1; done
    fi
  fi
  [ -z "$RUN_PID_DIR" ] || rm -rf "$RUN_PID_DIR"
}
