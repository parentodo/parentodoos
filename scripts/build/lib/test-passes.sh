# Sourced by scripts/local-build.sh at Step 1. Builds for testing once, runs the test passes and the coverage gate in
# the caller's shell, so its variables and traps apply.

source "$SCRIPT_DIR/lib/render-skip.sh"
source "$SCRIPT_DIR/lib/test-pass.sh"
source "$SCRIPT_DIR/lib/coverage-gate.sh"
source "$SCRIPT_DIR/lib/anchor-timeout.sh"
source "$SCRIPT_DIR/lib/formal-step.sh"

# ── Step 1: Run tests ───────────────────────────────────────────────────────
if phases_need_emulators; then
  # Formal verification gate (TLA+ model checking), when its inputs changed (lib/formal-step.sh)
  if [ "$FORMAL_CHECKED_BY_GATE" = true ]; then run_formal_scheduler_step gate; else run_formal_scheduler_step || exit 1; fi

  # Outside a build slot the emulators may sit at offset 0, on Firebase's default ports, which the rules suite
  # (offset 300 for the ports it names) can share; a slot's offset (10-190) never meets it.
  [ -n "${BUILD_SLOT:-}" ] || bg_wait "Firestore rules suite"
  bg_check

  # Start emulators for integration tests (set first: a TERM in the start's wait must reach cleanup_emulators)
  EMULATORS_STARTED=true
  if ! start_or_reuse_emulators "$REPO_DIR"; then
    log "ERROR: Failed to start Firebase emulators — aborting"
    exit 1
  fi
  cd "$IOS_DIR"
  if [ "${EMU_PORT_OFFSET:-0}" -ne 0 ]; then
    log "Offset emulator ports in use (auth $EMU_AUTH_PORT, firestore $EMU_FIRESTORE_PORT, functions $EMU_FUNCTIONS_PORT)"
  fi
  # Per-pass limit in seconds. Default: the unit pass limit from lib/unit-timeout.sh (9000 on Apple
  # silicon, 18000 on Intel; the full state graph replay, owner decision 2026-11-22), 4500 for the others.
  # TEST_TIMEOUT overrides every pass.
  source "$SCRIPT_DIR/lib/unit-timeout.sh"

  # One build-for-testing, then separate test-without-building passes:
  #   1. Unit pass        — ParentodoTests minus Integration/ and the replay suites — hermetic, coverage gate
  #   2. Replay runs      — one per row of build/replay-suites.txt that has no recorded pass for its inputs — beside
  #                         the unit pass on every other free simulator, and after the integration pass on this one
  #   3. Integration pass — ParentodoTests/Integration/ only — requires emulator, fresh process
  #   4. UI pass          — ParentodoUITests — its own scheme and build, needs Keychain/Firestore reset
  # Each pass is its own process → Firestore singleton + Firebase Auth Keychain
  # state is isolated → prevents MainActor/Firebase deadlock (see CLAUDE.md:
  # "통합 테스트 + 유닛 테스트 동시 실행 시 MainActor/Firebase 데드락 주의")
  # and prevents cached Auth sessions from skipping the UI-test login flow.

  TEST_OUTPUT_DIR="$IOS_DIR/build/test_output"
  if ! mkdir -p "$TEST_OUTPUT_DIR"; then
    log "ERROR: could not create test output directory: $TEST_OUTPUT_DIR"
    exit 1
  fi
  TEST_OUTPUT_DIR="$(cd "$TEST_OUTPUT_DIR" && pwd -P)"
  XCRESULT_UNIT="$TEST_OUTPUT_DIR/Parentodo-unit.xcresult"
  XCRESULT_ANCHOR="$TEST_OUTPUT_DIR/Parentodo-anchor.xcresult"
  XCRESULT_INTEGRATION="$TEST_OUTPUT_DIR/Parentodo-integration.xcresult"
  XCRESULT_UI="$TEST_OUTPUT_DIR/Parentodo-ui.xcresult"
  COVERAGE_SUMMARY_PATH="$TEST_OUTPUT_DIR/coverage-summary.json"
  rm -rf "$XCRESULT_UNIT" "$XCRESULT_ANCHOR" "$TEST_OUTPUT_DIR"/Parentodo-replay-* "$XCRESULT_INTEGRATION" "$XCRESULT_UI"
  rm -f "$COVERAGE_SUMMARY_PATH"
  : > "$BUILD_LOG"

  # ─── Integration test discovery ──────────────────────────────────────────
  # xcodebuild's -skip-testing/-only-testing flags match <TestTarget>/<TypeName>
  # identifiers, NOT directory paths, so each integration suite must be listed
  # individually. Rather than hard-coding names (brittle; new files get missed),
  # we auto-discover by scanning ParentodoTests/Integration/ for top-level test
  # declarations whose name ends in "Test" or "Tests".
  #
  # CONVENTION (enforced by this discovery, not by a build rule):
  #   1. Every integration test MUST live under parentodo-ios/ParentodoTests/Integration/
  #   2. Its top-level declaration MUST be `struct <Name>Tests` or `class <Name>Tests`
  #      (Swift Testing structs or XCTest classes both work).
  #   3. Helpers that aren't suites MUST NOT have a name ending in Test/Tests.
  # Break the convention and unit pass will include integration tests,
  # reintroducing the Firestore-singleton MainActor deadlock documented in
  # parentodo-ios/CLAUDE.md. See that file for the convention reminder.
  INTEGRATION_DIR="$IOS_DIR/ParentodoTests/Integration"
  INTEGRATION_SUITES=()
  while IFS= read -r name; do
    [ -n "$name" ] && INTEGRATION_SUITES+=("$name")
  done < <(
    grep -rhE '^[[:space:]]*(final[[:space:]]+class|class|struct)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*Tests?\b' \
        "$INTEGRATION_DIR" 2>/dev/null \
    | sed -E 's/^[[:space:]]*(final[[:space:]]+class|class|struct)[[:space:]]+([A-Za-z_][A-Za-z0-9_]*Tests?).*/\2/' \
    | sort -u
  )
  if [ "${#INTEGRATION_SUITES[@]}" -eq 0 ]; then
    log "ERROR: no integration suites found in $INTEGRATION_DIR; refusing an unfiltered pass"
    exit 1
  fi
  log "Discovered ${#INTEGRATION_SUITES[@]} integration suite(s): ${INTEGRATION_SUITES[*]}"

  # ─── Enforce integration test naming convention ──────────────────────────
  # Two violations would silently leak integration tests into the unit pass,
  # reintroducing the Firestore-singleton deadlock:
  #   (a) A file under Integration/ contains @Test or test* functions but
  #       declares no top-level `struct/class <Name>Tests` — auto-discovery
  #       can't route it into the integration pass. Test infrastructure
  #       (XCTestObservation conformers like FirestoreShutdownObserver) is
  #       exempt — they're helpers, not suites, and their test*-prefixed
  #       methods are protocol requirements, not test cases.
  #   (b) A file OUTSIDE Integration/ touches emulator helpers
  #       (EmulatorSetup, useEmulator) — it will join the unit pass and
  #       share Firestore state with whatever runs next.
  # Both are fail-fast errors. Fixing: rename the suite to end in `Tests`
  # or move the file under ParentodoTests/Integration/.
  VIOLATIONS=()
  if [ -d "$INTEGRATION_DIR" ]; then
    while IFS= read -r -d '' file; do
      # Skip XCTestObservation conformers — they're test-bundle lifecycle
      # infrastructure, not test suites. Their testBundleDidFinish /
      # testSuiteDidStart / etc. methods are protocol requirements.
      if grep -qE '\bXCTestObservation\b' "$file" 2>/dev/null; then
        continue
      fi
      if grep -E '(@Test\b|func[[:space:]]+test[A-Z_])' "$file" >/dev/null 2>&1 \
         && ! grep -E '^[[:space:]]*(final[[:space:]]+class|class|struct)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*Tests?\b' "$file" >/dev/null; then
        VIOLATIONS+=("A: $file — has test functions but no top-level \`struct/class <Name>Tests\` suite")
      fi
    done < <(find "$INTEGRATION_DIR" -type f -name '*.swift' -print0 2>/dev/null)
  fi
  while IFS= read -r file; do
    VIOLATIONS+=("B: $file — references emulator helpers from outside Integration/")
  done < <(
    grep -rlE --include='*.swift' '(EmulatorSetup|\.useEmulator\()' "$IOS_DIR/ParentodoTests" 2>/dev/null | grep -v -e "^${INTEGRATION_DIR}/" || true
  )
  if [ "${#VIOLATIONS[@]}" -gt 0 ]; then
    log "ERROR: Integration test convention violations — would leak into unit pass and trigger MainActor/Firestore deadlock:"
    for v in "${VIOLATIONS[@]}"; do log "  $v"; done
    log "See parentodo-ios/CLAUDE.md → '통합 테스트 네이밍 컨벤션' for rules."
    exit 1
  fi

  # Reconciler graph replay (owner rule Q-F3): the unit pass runs one shard in 16, the residue the first hex digit of
  # HEAD picks, so the commits rotate through all 256; the full merge gate sets FSCHED_GRAPH_SHARDS=all. The test
  # process reads both through xcodebuild's TEST_RUNNER_ variables (FormalReconcilerGraphCatalog.selectedShards). Only
  # the unit pass gets them, as a prefix on its call: an export would reach the replay runs and put the HEAD digit in
  # every replay cache key (lib/replay-cache.sh keys on the caller's TEST_RUNNER_ variables).
  FSCHED_GRAPH_ROTATION_DIGIT=$(git -C "$REPO_DIR" rev-parse --verify --quiet HEAD 2>/dev/null | cut -c1 || true)
  case "$FSCHED_GRAPH_ROTATION_DIGIT" in [0-9a-f]) ;; *) FSCHED_GRAPH_ROTATION_DIGIT=0 ;; esac
  FSCHED_GRAPH_ROTATION=$((16#$FSCHED_GRAPH_ROTATION_DIGIT))

  # Build filter flag arrays: skip integration suites for unit pass,
  # only integration suites for integration pass.
  SKIP_INTEGRATION_FLAGS=()
  ONLY_INTEGRATION_FLAGS=()
  for suite in "${INTEGRATION_SUITES[@]}"; do
    SKIP_INTEGRATION_FLAGS+=("-skip-testing:ParentodoTests/${suite}")
    ONLY_INTEGRATION_FLAGS+=("-only-testing:ParentodoTests/${suite}")
  done

  if phase_selected unit; then
    replay_plan
  fi
  if phase_selected unit || phase_selected integration; then
    build_for_testing
    bg_check
  fi

  # Pass 1: Unit tests. Coverage=YES, measures unit coverage %.
  #
  # `-parallel-testing-enabled NO` is also load-bearing for unit tests because
  # Swift Testing can run suites that mutate RescheduleCoordinator process-wide
  # notification state concurrently. Those tests intentionally verify a
  # process-wide invariant, so cross-suite interleaving turns deterministic
  # assertions into order-dependent failures.
  #
  # The render and felt suites in build/render-suites.txt are skipped while
  # their inputs match the last passing unit pass that ran them (render-skip.sh).
  # The felt-scroll suite is off unless PARENTODO_FELT_SCROLL=1 (owner decision 2026-11-22).
  # The suites in build/replay-suites.txt leave this pass for runs of their own (lib/replay-pass.sh).
  # PARENTODO_REPLAY_ONLY=1 (verify/nightly-replays.sh) leaves the unit pass out; the coverage gate then has no unit
  # bundle and fails, so a merge gate cannot pass with it.
  UNIT_BUNDLES=()
  if phase_selected unit; then
    render_skip_prepare "$REPO_DIR" "$SIMULATOR_ID" "$RENDER_NO_SKIP"
    replay_start
    if [ "${PARENTODO_REPLAY_ONLY:-0}" = 1 ]; then
      log "Unit tests NOT run: PARENTODO_REPLAY_ONLY=1; this run proves the replay suites only"
    else
      if ! TEST_RUNNER_FSCHED_GRAPH_ROTATION="$FSCHED_GRAPH_ROTATION" TEST_RUNNER_FSCHED_GRAPH_SHARDS="${FSCHED_GRAPH_SHARDS:-}" \
          run_test_pass "unit" "$SIMULATOR_ID" "$XCRESULT_UNIT" YES \
            "${SKIP_INTEGRATION_FLAGS[@]}" \
            ${RENDER_SKIP_FLAGS[@]+"${RENDER_SKIP_FLAGS[@]}"} \
            ${REPLAY_SKIP_FLAGS[@]+"${REPLAY_SKIP_FLAGS[@]}"} \
            "-skip-testing:ParentodoUITests" \
            "-parallel-testing-enabled" "NO"; then
        exit 1
      fi
      render_skip_record_pass "$REPO_DIR" "$SIMULATOR_ID"
      UNIT_BUNDLES+=("$XCRESULT_UNIT")
    fi
  fi
  bg_check

  # Pass 1b, merge gate only (--gate): the anchor graph shards the unit pass leaves out (it runs every 16th), on this
  # run's simulator after the unit pass, with their own limit (lib/anchor-timeout.sh). TEST_RUNNER_PARENTODO_ANCHOR_REPLAY
  # is set in a subshell, so no other pass, replay run or replay cache key sees it. Coverage YES like the build the
  # products come from; the coverage gate does not read this result. The suite runs on the main actor
  # (FamilyDataStore), so in-process parallel testing cannot speed it up.
  # GATE_ANCHOR_REPLAY_PASS (local-build.sh) is the pass's one switch; off, the gate says so here too.
  if phase_selected unit && [ "$GATE_ANCHOR_PASS" = true ] && [ "$GATE_ANCHOR_REPLAY_PASS" != on ]; then
    log "ANCHOR REPLAY PASS OFF (owner 2026-11-26, v1 without Guides): turn on with GATE_ANCHOR_REPLAY_PASS=on in scripts/build/local-build.sh"
  elif phase_selected unit && [ "$GATE_ANCHOR_PASS" = true ]; then
    run_pid_dir
    if ! ( export TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest
          run_test_pass "anchor" "$SIMULATOR_ID" "$XCRESULT_ANCHOR" YES \
            "-only-testing:ParentodoTests/FormalAnchorGraphReplayTests" \
            "-parallel-testing-enabled" "NO" ); then
      exit 1
    fi
  fi

  # Pass 2: Integration tests. Coverage=YES, measures Repository coverage.
  #
  # `-parallel-testing-enabled NO` is LOAD-BEARING here: Swift Testing runs
  # @Suite structs in parallel by default. `.serialized` only applies WITHIN
  # a suite. With 8 integration suites running concurrently under coverage
  # instrumentation, the Firebase gRPC C-core threads from each suite contend
  # for LLVM's profile runtime lock (`__llvm_profile_lock`) + Firestore's
  # internal shutdown lock, producing a non-progress deadlock that kills ~5
  # of 8 suites between 0.3s-300s. Removing this flag re-introduces the
  # 300s watchdog hang the 2026-04-13 refactor tried to work around with
  # 3-pass process isolation + FirestoreShutdownObserver — neither of which
  # is sufficient on its own.
  if phase_selected integration && ! run_test_pass "integration" "$SIMULATOR_ID" "$XCRESULT_INTEGRATION" YES \
        "${ONLY_INTEGRATION_FLAGS[@]}" \
        "-parallel-testing-enabled" "NO"; then
    exit 1
  fi

  if phase_selected unit; then
    replay_finish
    UNIT_BUNDLES+=(${REPLAY_BUNDLES[@]+"${REPLAY_BUNDLES[@]}"})
  fi
  bg_check

  if phase_selected ui; then
    # Before Pass 3: wipe the emulator's Firestore documents + Auth accounts via
    # the emulator REST API. We explicitly do NOT restart the emulator process:
    # `kill` is asynchronous, Firebase CLI spawns multiple child processes on
    # separate ports, and port-open checks during teardown are unreliable — a
    # zombie emulator's ports can stay open for seconds while the JVM dies.
    # Data wipe via REST gives the same deterministic blank
    # slate (no Firestore docs, no Auth accounts) without the teardown race.
    # See EmulatorSetup.clearFirestore/clearAuth — we mirror those REST paths.
    FIRESTORE_WIPE_URL="http://127.0.0.1:$EMU_FIRESTORE_PORT/emulator/v1/projects/parentodo-4e4c6/databases/(default)/documents"
    AUTH_WIPE_URL="http://127.0.0.1:$EMU_AUTH_PORT/emulator/v1/projects/parentodo-4e4c6/accounts"
    log "Wiping emulator data (Firestore + Auth) for UI pass..."
    # clearData notifies every registered listen target. A target left by the
    # integration host, which has already exited, makes the emulator answer 499
    # CANCELLED once and then drop that target, so the next wipe succeeds.
    # Measured: the host's last connection closed 3s before a 499, and a retry
    # 0.5s later returned 200. Any other status is a real failure.
    wipe_status=""
    for wipe_attempt in 1 2 3; do
      wipe_status="$(curl -sS -o /dev/null -w '%{http_code}' -X DELETE "$FIRESTORE_WIPE_URL")" || wipe_status="000"
      [ "$wipe_status" = 499 ] || break
      log "Firestore wipe attempt $wipe_attempt got HTTP 499 (stale listen target); retrying"
      sleep 0.5
    done
    if [ "$wipe_status" != 200 ]; then
      log "ERROR: Failed to wipe Firestore emulator at $FIRESTORE_WIPE_URL (HTTP $wipe_status)"
      exit 1
    fi
    if ! curl -fsS -X DELETE "$AUTH_WIPE_URL" > /dev/null; then
      log "ERROR: Failed to wipe Auth emulator at $AUTH_WIPE_URL"
      exit 1
    fi
    # Sanity check: emulator still healthy after wipe (no Java process crash).
    if ! emulators_running; then
      log "ERROR: Emulators became unhealthy after data wipe"
      exit 1
    fi
    log "Emulator wiped — ready for UI pass"

    # Pass 3: UI tests. Reset the simulator Keychain before the Auth UI pass
    # and sign the simulator app with the dev team above; Firebase Auth stores
    # sessions in Keychain, and unsigned/no-signing UI runs fail after tapping
    # Continue with a generic keychain-access error. Emulator Auth/Firestore data
    # is also reset and seeded inside LoginUITest so targeted UI runs are stable.
    if [ "${PARENTODO_SKIP_KEYCHAIN_RESET:-0}" = "1" ]; then
      log "Skipping simulator Keychain reset as requested; UI Auth may fail with stale credentials"
    else
      log "Resetting simulator Keychain for UI Auth pass..."
      if ! xcrun simctl keychain "$SIMULATOR_ID" reset >/dev/null 2>&1; then
        log "WARN: Could not reset simulator Keychain; continuing with --resetAuth app launch argument"
      fi
    fi
  fi

  if phase_selected ui && ! run_test_pass "ui" "$SIMULATOR_ID" "$XCRESULT_UI" NO \
        "-only-testing:ParentodoUITests" \
        "-maximum-concurrent-test-simulator-destinations" "1" \
        "-parallel-testing-enabled" "NO"; then
    exit 1
  fi
  # ── Step 2: Check code coverage ──────────────────────────────────────────
  coverage_gate ${UNIT_BUNDLES[@]+"${UNIT_BUNDLES[@]}"}

  if ! phases_all_selected; then
    rm -f "$COVERAGE_SUMMARY_PATH"
    log "Removed coverage-summary.json: --phase skipped a test phase, so this run is not release evidence"
  fi

  # Clean test bundle artifacts from app to prevent launch crashes.
  # xcodebuild test embeds ParentodoTests.xctest in PlugIns/, but a subsequent
  # incremental build won't remove it — causing the app to crash on launch
  # when it tries to load the missing test bundle.
  log "Cleaning test artifacts from app bundle..."
  find "$DERIVED_DATA_PATH/Build/Products" \
    -type d -path "*/Parentodo.app/PlugIns/*.xctest" -prune -exec rm -rf {} + 2>/dev/null || true
else
  log "Skipping tests and coverage check (--skip-tests or --phase)"
fi
