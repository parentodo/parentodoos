# Sourced by test-passes.sh. build_for_testing builds the Parentodo test plan once; run_test_pass runs one pass against
# those products with test-without-building, on its own simulator, result bundle and log (pass_log <label>).

source "$SCRIPT_DIR/lib/ui-test-lock.sh"

# Sets BUILD_XCTESTRUN. Same scheme, test plan, coverage, DerivedData and destination as the old per-pass builds; the
# emulator port offset is a build setting, so it is baked into the products here.
build_for_testing() {
  local start
  start=$(date +%s)
  m4_destination "local-build build-for-testing" "platform=iOS Simulator,id=$SIMULATOR_ID" || exit 2
  log "Building for testing once (log: $BUILD_LOG)..."
  if ! xcodebuild build-for-testing \
      -project "$IOS_DIR/Parentodo.xcodeproj" \
      -scheme Parentodo -testPlan Parentodo \
      -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
      -derivedDataPath "$DERIVED_DATA_PATH" \
      -enableCodeCoverage YES \
      CODE_SIGN_IDENTITY=- \
      "PARENTODO_EMULATOR_PORT_OFFSET=$EMU_PORT_OFFSET" \
      >> "$BUILD_LOG" 2>&1; then
    log "Build for testing FAILED ($(($(date +%s) - start))s); last $FAIL_TAIL lines of $BUILD_LOG:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi
  BUILD_XCTESTRUN="$(ls -t "$DERIVED_DATA_PATH"/Build/Products/Parentodo_Parentodo_*.xctestrun 2>/dev/null | sed -n 1p)"
  if [ -z "$BUILD_XCTESTRUN" ]; then
    log "ERROR: build-for-testing left no Parentodo_Parentodo_*.xctestrun in $DERIVED_DATA_PATH/Build/Products"
    exit 1
  fi
  log "Build for testing succeeded ($(($(date +%s) - start))s): $BUILD_XCTESTRUN"
}

# Args: <variable name> <default>. Prints the variable as base-10 whole seconds, or the default when it is unset or
# empty. A value with anything but digits, more than 9 digits, or 0 prints an ERROR line on stderr and returns 1.
test_pass_seconds_setting() {
  local name="$1" default="$2" value
  value="${!name:-}"
  if [ -z "$value" ]; then printf '%s\n' "$default"; return 0; fi
  case "$value" in
    *[!0-9]*) ;;
    *) if [ "${#value}" -le 9 ] && [ $((10#$value)) -ge 1 ]; then printf '%s\n' "$((10#$value))"; return 0; fi ;;
  esac
  echo "$LOG_PREFIX ERROR: $name=$value is not a whole number of seconds of 1 or more, so the pass does not start. Fix: unset it for the default ($default s), or set digits only, such as $default." >&2
  return 1
}

# Args: <xcodebuild-pid-file> <stopped-file> <pass-log> <reason>. Stops a pass for a watchdog: records that it was stopped
# (run_test_pass fails such a pass even when xcodebuild exits 0 on the TERM), prints the reason and the log tail, and
# kills xcodebuild and its children.
# test_pass_alive <pid> <start> [<check>]: the pid is alive (kill -0, no fork), and when <check> is 1 also still the
# process that started at <start> (proc_start, a ps), so a once-a-second check forks no ps.
test_pass_alive() {
  kill -0 "$1" 2>/dev/null || return 1
  [ "${3:-}" != 1 ] || proc_same_start "$1" "$2"
}
test_pass_stop() {
  local pid_file="$1" stopped_file="$2" pass_log_path="$3" reason="$4" xcode_pid=""
  xcode_pid=$(cat "$pid_file" 2>/dev/null || true)
  kill -0 "$xcode_pid" 2>/dev/null || return 0
  printf '%s\n' "$reason" > "$stopped_file"
  echo ""
  echo "$LOG_PREFIX $(date '+%H:%M:%S') $reason"
  echo "$LOG_PREFIX Last activity in $pass_log_path:"
  tail -5 "$pass_log_path"
  kill "$xcode_pid" 2>/dev/null
  pkill -TERM -P "$xcode_pid" 2>/dev/null || true
  sleep 1
  pkill -KILL -P "$xcode_pid" 2>/dev/null || true
}

# Args: <label> <simulator> <xcresult-path> <coverage YES|NO> <filter-flag>...
run_test_pass() {
  local label="$1" simulator="$2" xcresult="$3" coverage="$4"
  shift 4
  local filter_flags=("$@") pass_timeout pass_log_path
  pass_log_path="$(pass_log "$label")"

  case "$label" in
    unit|replay-*) pass_timeout=$(unit_pass_timeout_seconds) ;;
    *) pass_timeout="${TEST_TIMEOUT:-4500}" ;;
  esac
  if [ -z "${TEST_TIMEOUT:-}" ] && [ "$label" = anchor ]; then pass_timeout=$(anchor_pass_timeout_seconds); fi
  # A replay row's own limit (its timeout column in build/replay-suites.txt); TEST_TIMEOUT still overrides every pass.
  [ -n "${TEST_TIMEOUT:-}" ] || [ -z "${REPLAY_PASS_TIMEOUT:-}" ] || pass_timeout="$REPLAY_PASS_TIMEOUT"
  # The stall settings are read as base-10 whole seconds (08 is 8, not a bash octal error). A value that is not digits
  # only, or is 0, fails the pass here with a message, before any test runs: it never turns a watchdog off.
  local stall_seconds stall_poll
  stall_seconds=$(test_pass_seconds_setting PARENTODO_TEST_STALL_SECONDS 900) || return 1
  stall_poll=$(test_pass_seconds_setting PARENTODO_TEST_STALL_POLL_SECONDS 15) || return 1 # bound-ok: poll interval, limits no work
  log "Running $label tests on $simulator (timeout: ${pass_timeout}s, log: $pass_log_path)..."
  local pass_start
  pass_start=$(date +%s)
  : > "$pass_log_path"

  m4_destination "local-build $label pass" "platform=iOS Simulator,id=$simulator" || return 1
  local command=() settings=()
  if [ "$label" = "ui" ]; then
    ui_test_lock_acquire "$simulator" "local-build UI pass" || return 1
    if ! node "$SCRIPT_DIR/ui-test-simulator.js" prepare "$simulator"; then
      ui_test_lock_release "$simulator"
      return 1
    fi
    command=(xcodebuild test -project "$IOS_DIR/Parentodo.xcodeproj" -scheme ParentodoUITests -derivedDataPath "$DERIVED_DATA_PATH")
    settings=(CODE_SIGN_IDENTITY=- "PARENTODO_EMULATOR_PORT_OFFSET=$EMU_PORT_OFFSET")
  else
    # -xctestrun names the products. Each pass gets its own -derivedDataPath for its logs and profile data, so passes on
    # two simulators never share one, and nothing lands in ~/Library/Developer/Xcode/DerivedData on the root disk.
    command=(xcodebuild test-without-building -xctestrun "$BUILD_XCTESTRUN" -derivedDataPath "$DERIVED_DATA_PATH/TestRuns/$label")
  fi

  local status_file pid_file
  status_file=$(mktemp "/tmp/parentodo-${label}-xcodebuild-status.XXXXXX")
  pid_file=$(mktemp "/tmp/parentodo-${label}-xcodebuild-pid.XXXXXX")
  rm -f "$status_file"
  run_pid_dir

  (
    set +e
    ( run_record_self || exit 143
      exec "${command[@]}" \
        -destination "platform=iOS Simulator,id=$simulator" \
        -enableCodeCoverage "$coverage" \
        -resultBundlePath "$xcresult" \
        "${filter_flags[@]}" \
        ${settings[@]+"${settings[@]}"} \
        2>&1 ) &
    local xcodebuild_pid=$!
    echo "$xcodebuild_pid" > "$pid_file"
    wait "$xcodebuild_pid"
    echo "$?" > "$status_file"
    rm -f "$RUN_PID_DIR/$xcodebuild_pid"
  ) | tee -a "$pass_log_path" | while IFS= read -r line; do
      case "$line" in
        *"Test Case"*"started"*)
          TEST_NAME=$(echo "$line" | sed "s/.*'\(.*\)'.*/\1/")
          echo "$LOG_PREFIX $(date '+%H:%M:%S')   ▶ $TEST_NAME" ;;
        *"Test Case"*"passed"*)
          TEST_NAME=$(echo "$line" | sed "s/.*'\(.*\)'.*/\1/")
          DURATION=$(echo "$line" | grep -oE '\([0-9.]+ seconds\)' || echo "")
          echo "$LOG_PREFIX $(date '+%H:%M:%S')   ✓ $TEST_NAME $DURATION" ;;
        *"Test Case"*"failed"*)
          TEST_NAME=$(echo "$line" | sed "s/.*'\(.*\)'.*/\1/")
          echo "$LOG_PREFIX $(date '+%H:%M:%S')   ✗ $TEST_NAME" ;;
        *"error:"*)
          echo "$LOG_PREFIX $(date '+%H:%M:%S')   ⚠ $line" ;;
        *"BUILD FAILED"*|*"BUILD SUCCEEDED"*|*"** TEST"*)
          echo "$LOG_PREFIX $(date '+%H:%M:%S') $line" ;;
      esac
    done &
  local filter_pid=$!

  # Two watchdogs, each able to end the pass alone. The timeout watchdog kills xcodebuild when the pass outlives its
  # timeout. The stall watchdog kills it when the raw pass log has not grown for the stall time: a test that hangs, or
  # XCTest relaunching after an allowance timeout and running nothing (train 1 sat 900 s like that). The stall time is
  # three times the test plan's 300 s allowance, so a slow test that still runs is never cut, and a hang ends in minutes
  # instead of at the pass timeout. A pass either watchdog stopped fails, whatever xcodebuild exits with, and a stall
  # watchdog that breaks stops the pass too, so neither ends in a hang. The xcodebuild status is captured explicitly
  # instead of trusting the log-filtering pipeline status; otherwise a clean EOF from `while read` can trip
  # `set -euo pipefail` after a successful "** TEST SUCCEEDED **".
  local stopped_file
  stopped_file=$(mktemp "/tmp/parentodo-${label}-watchdog-stopped.XXXXXX")
  rm -f "$stopped_file"
  log "$label stall check: the pass fails after ${stall_seconds}s with no new output in $pass_log_path"
  # Each watchdog sleeps in 1 s steps and ends within a second once the pass's shell is gone (kill -0 each step, the
  # start time each poll, so a reused pid does not keep it alive). A group KILL that lands while a watchdog forks misses
  # the new child (review r2), and an orphan must not poll on for an hour or hold the caller's output.
  local pass_shell_pid pass_shell_start
  pass_shell_pid="$(exec sh -c 'echo $PPID')" # bash 3.2 has no BASHPID; the same idiom as run_record_self
  pass_shell_start=$(proc_start "$pass_shell_pid")
  (
    # Absolute path: a fixture that stubs sleep on PATH must not fire this early.
    # The redirect keeps an orphaned sleep from holding a spawnSync caller's pipe; a TERM ends the watchdog after the
    # current 1 s sleep.
    run_record_self "$label-timeout" || exit 0
    exec </dev/null
    trap 'exit 0' TERM
    local started=$SECONDS
    while [ $((SECONDS - started)) -lt "$pass_timeout" ]; do
      /bin/sleep 1 >/dev/null 2>&1
      test_pass_alive "$pass_shell_pid" "$pass_shell_start" "$(( (SECONDS - started) % stall_poll == 0 ))" || exit 0
    done
    test_pass_stop "$pid_file" "$stopped_file" "$pass_log_path" "TIMEOUT: $label tests stuck for ${pass_timeout}s!"
  ) &
  local watchdog_pid=$!
  (
    run_record_self "$label-stall" || exit 0
    exec </dev/null
    local loop_pid="" stopped="" rc=0 outer_pid outer_start
    outer_pid="$(exec sh -c 'echo $PPID')"
    outer_start=$(proc_start "$outer_pid")
    trap 'stopped=1; [ -z "$loop_pid" ] || kill "$loop_pid" 2>/dev/null' TERM
    # The loop runs in its own subshell, so an error in it (exit status other than 3 or 4) is seen here and stops the
    # pass. It holds none of the caller's output (the watchdog prints the result), and it exits 4 within a second once
    # this watchdog or the pass is gone, so killing the watchdog alone leaves nothing behind.
    (
      exec >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-
      started=$(date +%s)
      last_change=$started
      last_size=-1
      while :; do
        step=$stall_poll
        now=$(date +%s)
        [ $((stall_seconds - (now - last_change))) -ge "$step" ] || step=$((stall_seconds - (now - last_change)))
        [ "$step" -ge 1 ] || step=1
        slept=0
        while [ "$slept" -lt "$step" ]; do
          /bin/sleep 1
          slept=$((slept + 1))
          [ "$slept" -lt "$step" ] && check="" || check=1
          test_pass_alive "$outer_pid" "$outer_start" "$check" && test_pass_alive "$pass_shell_pid" "$pass_shell_start" "$check" || exit 4
        done
        now=$(date +%s)
        size=$(($(wc -c < "$pass_log_path" 2>/dev/null || echo 0)))
        if [ "$size" -ne "$last_size" ]; then last_size=$size; last_change=$now; fi
        [ $((now - last_change)) -lt "$stall_seconds" ] || exit 3
      done
    ) &
    loop_pid=$!
    [ -n "$stopped" ] || wait "$loop_pid" || rc=$?
    if [ -n "$stopped" ]; then kill "$loop_pid" 2>/dev/null; exit 0; fi
    [ "$rc" -ne 4 ] || exit 0
    if [ "$rc" -eq 3 ]; then
      test_pass_stop "$pid_file" "$stopped_file" "$pass_log_path" "STALL: $label tests wrote no output for ${stall_seconds}s (a hung test, or an XCTest relaunch that runs nothing)!"
    else
      test_pass_stop "$pid_file" "$stopped_file" "$pass_log_path" "ERROR: the $label stall watchdog failed (exit $rc); the pass is stopped so it cannot hang!"
    fi
  ) &
  local stall_watchdog_pid=$!

  wait "$filter_pid" 2>/dev/null || true
  local pipe_exit=1
  if [ -f "$status_file" ]; then
    pipe_exit=$(cat "$status_file" 2>/dev/null || echo 1)
  fi
  rm -f "$status_file" "$pid_file"

  kill "$watchdog_pid" 2>/dev/null; wait "$watchdog_pid" 2>/dev/null || true
  rm -f "$RUN_PID_DIR/$watchdog_pid"
  kill "$stall_watchdog_pid" 2>/dev/null; wait "$stall_watchdog_pid" 2>/dev/null || true
  rm -f "$RUN_PID_DIR/$stall_watchdog_pid"
  local stopped_reason=""
  if [ -f "$stopped_file" ]; then stopped_reason=$(cat "$stopped_file" 2>/dev/null || true); fi
  rm -f "$stopped_file"
  # A pass a watchdog stopped fails, whatever xcodebuild exited with after the TERM.
  if [ -n "$stopped_reason" ] && [ "$pipe_exit" -eq 0 ]; then pipe_exit=1; fi

  local pass_end
  pass_end=$(date +%s)
  if [ "$pipe_exit" -eq 0 ]; then
    # A renamed or unmatched suite exits 0 and prints no test count, so the
    # exit status alone cannot prove this pass ran anything.
    local executed
    executed="$(grep -aoE 'Executed [0-9]+ test|Test run with [0-9]+ test' "$pass_log_path" \
      | grep -oE '[0-9]+' | sort -n | tail -1 || true)"
    if [ -z "$executed" ]; then
      log "ERROR: $label tests reported no executed-test count; this pass proves nothing (log: $pass_log_path)"
      ui_test_lock_release "$simulator"
      return 1
    fi
    if [ "$executed" -eq 0 ]; then
      log "ERROR: $label tests executed 0 tests; a renamed or deleted suite proves nothing (log: $pass_log_path)"
      ui_test_lock_release "$simulator"
      return 1
    fi
    log "$label tests passed ($((pass_end - pass_start))s, $executed executed)"
    ui_test_lock_release "$simulator"
    return 0
  else
    log "$label tests FAILED ($((pass_end - pass_start))s) — last $FAIL_TAIL lines of $pass_log_path:"
    tail -"$FAIL_TAIL" "$pass_log_path"
    ui_test_lock_release "$simulator"
    return 1
  fi
}
