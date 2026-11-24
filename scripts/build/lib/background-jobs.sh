# Sourced by local-build.sh. Runs suites that need no simulator (rules, functions) and the replay pass beside the iOS
# work. Each job writes its output to its own log and its exit status to <log>.status when it ends. bg_check fails the
# build at the first job that ended badly; bg_wait waits for one job, bg_wait_all for every job. Uses log and FAIL_TAIL.

BG_LABELS=()
BG_PIDS=()
BG_LOGS=()

# bg_start <label> <log> <command...>: the command runs in a subshell, so a shell function works too.
bg_start() {
  local label="$1" job_log="$2"
  shift 2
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

_bg_kill_tree() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null || true); do _bg_kill_tree "$child"; done
  kill -TERM "$1" 2>/dev/null || true
}

# For the EXIT trap: stops every job still running, with its children (xcodebuild, firebase emulators:exec).
bg_stop_all() {
  local pid
  for pid in ${BG_PIDS[@]+"${BG_PIDS[@]}"}; do
    [ -z "$pid" ] || _bg_kill_tree "$pid"
  done
}
