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

  # Watchdog: kill xcodebuild when the pass outlives its timeout, or when its log stops growing for the stall time (a
  # test that hangs, or XCTest relaunching after an allowance timeout and running nothing: train 1 sat 900 s like that).
  # The stall time is three times the test plan's 300 s allowance, so a slow test that still runs is never cut, and a
  # hang ends in minutes instead of at the pass timeout. The xcodebuild status is captured explicitly instead of trusting
  # the log-filtering pipeline status; otherwise a clean EOF from `while read` can trip `set -euo pipefail` after a
  # successful "** TEST SUCCEEDED **".
  local stall_seconds stall_poll
  stall_seconds="${PARENTODO_TEST_STALL_SECONDS:-900}"
  stall_poll="${PARENTODO_TEST_STALL_POLL_SECONDS:-15}" # bound-ok: poll interval, limits no work
  case "$stall_seconds" in ''|0|*[!0-9]*) stall_seconds=900 ;; esac
  case "$stall_poll" in ''|0|*[!0-9]*) stall_poll=15 ;; esac # bound-ok: poll interval, limits no work
  log "$label stall check: the pass fails after ${stall_seconds}s with no new output in $pass_log_path"
  (
    # Absolute path: a fixture that stubs sleep on PATH must not fire this early.
    # The redirect keeps an orphaned sleep from holding a spawnSync caller's pipe.
    # The TERM that ends the watchdog ends its sleep too, wherever it lands: before the sleep starts, before its pid is
    # known, or during the wait. Killed alone, the shell left the sleep running for up to an hour after the pass.
    run_record_self || exit 0
    local sleep_pid="" stopped="" started now size last_size=-1 last_change step reason=""
    trap 'stopped=1; [ -z "$sleep_pid" ] || kill "$sleep_pid" 2>/dev/null' TERM
    started=$(date +%s)
    last_change=$started
    while [ -z "$reason" ]; do
      now=$(date +%s)
      step=$stall_poll
      [ $((pass_timeout - (now - started))) -ge "$step" ] || step=$((pass_timeout - (now - started)))
      [ $((stall_seconds - (now - last_change))) -ge "$step" ] || step=$((stall_seconds - (now - last_change)))
      [ "$step" -ge 1 ] || step=1
      /bin/sleep "$step" >/dev/null 2>&1 &
      sleep_pid=$!
      [ -n "$stopped" ] || wait "$sleep_pid"
      if [ -n "$stopped" ]; then kill "$sleep_pid" 2>/dev/null; exit 0; fi
      sleep_pid=""
      now=$(date +%s)
      size=$(($(wc -c < "$pass_log_path" 2>/dev/null || echo 0)))
      if [ "$size" -ne "$last_size" ]; then last_size=$size; last_change=$now; fi
      if [ $((now - started)) -ge "$pass_timeout" ]; then
        reason="TIMEOUT: $label tests stuck for ${pass_timeout}s!"
      elif [ $((now - last_change)) -ge "$stall_seconds" ]; then
        reason="STALL: $label tests wrote no output for ${stall_seconds}s (a hung test, or an XCTest relaunch that runs nothing)!"
      fi
    done
    local xcode_pid=""
    xcode_pid=$(cat "$pid_file" 2>/dev/null || true)
    if kill -0 "$xcode_pid" 2>/dev/null; then
      echo ""
      echo "$LOG_PREFIX $(date '+%H:%M:%S') $reason"
      echo "$LOG_PREFIX Last activity in $pass_log_path:"
      tail -5 "$pass_log_path"
      kill "$xcode_pid" 2>/dev/null
      pkill -TERM -P "$xcode_pid" 2>/dev/null || true
      sleep 1
      pkill -KILL -P "$xcode_pid" 2>/dev/null || true
    fi
  ) &
  local watchdog_pid=$!

  wait "$filter_pid" 2>/dev/null || true
  local pipe_exit=1
  if [ -f "$status_file" ]; then
    pipe_exit=$(cat "$status_file" 2>/dev/null || echo 1)
  fi
  rm -f "$status_file" "$pid_file"

  kill "$watchdog_pid" 2>/dev/null; wait "$watchdog_pid" 2>/dev/null || true
  rm -f "$RUN_PID_DIR/$watchdog_pid"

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
