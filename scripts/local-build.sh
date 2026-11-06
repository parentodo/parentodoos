#!/bin/bash
# Local build script for Parentodo iOS.
#
# Usage:
#   ./scripts/local-build.sh              # test + coverage check + build + run in simulator
#   ./scripts/local-build.sh --device      # build + install on connected USB device
#   ./scripts/local-build.sh --skip-tests  # build without tests/coverage
#   ./scripts/local-build.sh --min-coverage 80  # override minimum coverage (default: 80)
#   ./scripts/local-build.sh --clean        # clean stale DerivedData before building
#   ./scripts/local-build.sh --clean-only   # just clean stale data, no build

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
IOS_DIR="$REPO_DIR/parentodo-ios"
LOG_PREFIX="[local-build]"
CALLER_DERIVED_DATA_PATH="${XCODEBUILD_DERIVED_DATA_PATH:-}"
SIMULATOR_ID="${PARENTODO_SIMULATOR_ID:-}"
PREFLIGHT_DD_HANDOFF="/tmp/parentodo-preflight-dd-path.$$"
PREFLIGHT_DD_HANDOFF_OWNED=false
PREFLIGHT_DD_PATH=""
DERIVED_DATA_PATH=""
EMULATORS_STARTED=false

# ── Parse arguments ──────────────────────────────────────────────────────────
DEVICE=false
SKIP_TESTS=false
MIN_COVERAGE=80  # Merged unit + integration coverage
CLEAN=false
CLEAN_ONLY=false
SKIP_PREFLIGHT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)
      DEVICE=true
      shift
      ;;
    --skip-tests)
      SKIP_TESTS=true
      shift
      ;;
    --clean)
      CLEAN=true
      shift
      ;;
    --clean-only)
      CLEAN_ONLY=true
      shift
      ;;
    --skip-preflight)
      SKIP_PREFLIGHT=true
      shift
      ;;
    --min-coverage)
      if [[ -z "${2:-}" ]]; then
        echo "$LOG_PREFIX ERROR: --min-coverage requires a number (e.g. 80)" >&2
        exit 1
      fi
      MIN_COVERAGE="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--skip-tests] [--device] [--min-coverage N] [--clean] [--clean-only]"
      echo ""
      echo "Options:"
      echo "  --skip-tests       Skip running tests and coverage check"
      echo "  --device           Build and install on connected USB device"
      echo "  --min-coverage N   Minimum merged unit + integration coverage percentage (default: $MIN_COVERAGE)"
      echo "  --clean            Clean stale DerivedData before building"
      echo "  --clean-only       Just clean stale data, no build"
      echo "  --skip-preflight   Skip the 14-check preflight-doctor (not recommended)"
      echo "  PARENTODO_SIMULATOR_ID  Caller-owned simulator UDID for tests and app launch"
      echo "  -h, --help         Show this help"
      exit 0
      ;;
    *)
      echo "$LOG_PREFIX ERROR: Unknown option '$1'" >&2
      exit 1
      ;;
  esac
done

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }

# shellcheck source=scripts/emulator-lib.sh
source "$SCRIPT_DIR/emulator-lib.sh"

BUILD_LOG="${PARENTODO_BUILD_LOG:-/tmp/parentodo-build.log}"
FAIL_TAIL=30  # lines to show on failure

cd "$IOS_DIR" || { echo "$LOG_PREFIX ERROR: parentodo-ios/ not found" >&2; exit 1; }
IOS_DIR="$(pwd -P)"

cleanup_preflight_handoff() {
  local exit_status=$?
  if [ "$PREFLIGHT_DD_HANDOFF_OWNED" = true ] \
     && [ -f "$PREFLIGHT_DD_HANDOFF" ] \
     && [ ! -L "$PREFLIGHT_DD_HANDOFF" ]; then
    rm -f "$PREFLIGHT_DD_HANDOFF" || true
  fi
  return "$exit_status"
}

cleanup_local_build() {
  local exit_status=$?
  if [ "$EMULATORS_STARTED" = true ]; then
    cleanup_emulators || true
  fi
  cleanup_preflight_handoff
  return "$exit_status"
}

create_preflight_handoff() {
  if [ -e "$PREFLIGHT_DD_HANDOFF" ] || [ -L "$PREFLIGHT_DD_HANDOFF" ]; then
    log "ERROR: refusing pre-existing DerivedData handoff: $PREFLIGHT_DD_HANDOFF"
    return 1
  fi
  if ! (umask 077; set -o noclobber; : > "$PREFLIGHT_DD_HANDOFF"); then
    log "ERROR: could not create DerivedData handoff: $PREFLIGHT_DD_HANDOFF"
    return 1
  fi
  PREFLIGHT_DD_HANDOFF_OWNED=true
}

validate_derived_data_path() {
  local candidate="$1"
  local source="$2"

  if [ -z "$candidate" ]; then
    log "ERROR: $source DerivedData path is empty"
    return 1
  fi
  case "$candidate" in
    /*) ;;
    *)
      log "ERROR: $source DerivedData path must be absolute: $candidate"
      return 1
      ;;
  esac
  if [ -L "$candidate" ]; then
    log "ERROR: $source DerivedData path must not be a symlink: $candidate"
    return 1
  fi
  if ! mkdir -p "$candidate"; then
    log "ERROR: could not create $source DerivedData path: $candidate"
    return 1
  fi
  if [ ! -d "$candidate" ] || [ -L "$candidate" ] || [ ! -w "$candidate" ]; then
    log "ERROR: $source DerivedData path is not a writable non-symlink directory: $candidate"
    return 1
  fi
  if ! DERIVED_DATA_PATH="$(cd "$candidate" && pwd -P)"; then
    log "ERROR: could not canonicalize $source DerivedData path: $candidate"
    return 1
  fi
}

select_derived_data_path() {
  local source
  local candidate
  if [ -n "$CALLER_DERIVED_DATA_PATH" ]; then
    source="caller"
    candidate="$CALLER_DERIVED_DATA_PATH"
  elif [ -n "$PREFLIGHT_DD_PATH" ]; then
    source="preflight handoff"
    candidate="$PREFLIGHT_DD_PATH"
  else
    source="worktree-isolated"
    if ! candidate="$("$SCRIPT_DIR/xcodebuild-isolated.sh" --print-derived-data-path)"; then
      log "ERROR: could not resolve the isolated DerivedData path"
      return 1
    fi
  fi
  if ! validate_derived_data_path "$candidate" "$source"; then
    return 1
  fi
  export XCODEBUILD_DERIVED_DATA_PATH="$DERIVED_DATA_PATH"
  log "Using $source DerivedData: $DERIVED_DATA_PATH"
}

trap cleanup_local_build EXIT
# ── Step 0a: Preflight doctor (14 environment checks) ───────────────────────
# Runs BEFORE DerivedData cleanup so a refusal aborts without side effects.
# Skip with --skip-preflight (strongly discouraged).
if [ "$SKIP_PREFLIGHT" = false ] && [ "$CLEAN_ONLY" = false ]; then
  if ! create_preflight_handoff; then
    exit 1
  fi
  log "Running preflight-doctor..."
  if PREFLIGHT_DD_HANDOFF_PATH="$PREFLIGHT_DD_HANDOFF" "$SCRIPT_DIR/preflight-doctor.sh"; then
    :  # exit 0: ok
  else
    pf_exit=$?
    case "$pf_exit" in
      1) log "Preflight applied auto-fixes — continuing build." ;;
      2) log "ERROR: preflight-doctor REFUSED the build. See /tmp/parentodo-preflight.json" >&2
         exit 2 ;;
      *) log "ERROR: preflight-doctor exited unexpectedly (code $pf_exit)" >&2
         exit "$pf_exit" ;;
    esac
  fi
  if [ ! -f "$PREFLIGHT_DD_HANDOFF" ] || [ -L "$PREFLIGHT_DD_HANDOFF" ]; then
    log "ERROR: preflight DerivedData handoff was not preserved by this invocation"
    exit 1
  fi
  PREFLIGHT_DD_PATH="$(<"$PREFLIGHT_DD_HANDOFF")"
fi

# ── Step 0: Clean stale DerivedData ─────────────────────────────────────────
if [ "$CLEAN_ONLY" = true ]; then
  log "Cleaning stale DerivedData..."
  "$SCRIPT_DIR/clean-derived-data.sh" --force
  log "Done."
  exit 0
fi
if ! select_derived_data_path; then
  exit 1
fi

if [ "$CLEAN" = true ]; then
  log "Cleaning stale DerivedData before build..."
  "$SCRIPT_DIR/clean-derived-data.sh" --force
fi

if [ "$DEVICE" = false ] || [ "$SKIP_TESTS" = false ]; then
  if [[ ! "$SIMULATOR_ID" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; then
    log "ERROR: set PARENTODO_SIMULATOR_ID to a caller-owned simulator UDID"
    exit 1
  fi
fi

log "Regenerating Xcode project..."
(cd "$IOS_DIR" && xcodegen generate)

# ── Step 1: Run tests ───────────────────────────────────────────────────────
if [ "$SKIP_TESTS" = false ]; then
  # Formal verification gate (TLA+ model checking)
  FORMAL_CHECK_SCRIPT="$REPO_DIR/.agents/skills/formal-scheduler/check.sh"
  if [ -x "$FORMAL_CHECK_SCRIPT" ]; then
    log "Running formal scheduler verification (TLA+ invariants)..."
    if ! "$FORMAL_CHECK_SCRIPT" > /dev/null 2>&1; then
      log "ERROR: Formal verification gate failed! Check .agents/skills/formal-scheduler/ for details."
      exit 1
    fi
    log "Formal verification passed."
  fi

  # Start emulators for integration tests
  if ! start_or_reuse_emulators "$REPO_DIR"; then
    log "ERROR: Failed to start Firebase emulators — aborting"
    exit 1
  fi
  cd "$IOS_DIR"
  EMULATORS_STARTED=true
  if [ "${EMU_PORT_OFFSET:-0}" -ne 0 ]; then
    if [ "$SKIP_TESTS" = false ]; then
      log "ERROR: this worktree runs the emulator suite on offset ports (auth $EMU_AUTH_PORT, firestore $EMU_FIRESTORE_PORT) because another suite holds 9099/8080, and the iOS tests still dial the default ports."
      log "ERROR: run tests from the primary checkout, or pass --skip-tests for a build-only run."
      exit 1
    fi
    log "Offset emulator ports in use (auth $EMU_AUTH_PORT, firestore $EMU_FIRESTORE_PORT)"
  fi
  TEST_TIMEOUT=${TEST_TIMEOUT:-900}  # 15 minutes default per pass, override with env var

  # Tests are split into three separate xcodebuild invocations:
  #   1. Unit pass        — ParentodoTests minus Integration/ — fast, hermetic, coverage gate
  #   2. Integration pass — ParentodoTests/Integration/ only — requires emulator, fresh process
  #   3. UI pass          — ParentodoUITests — simulator-driven, needs Keychain/Firestore reset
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
  XCRESULT_INTEGRATION="$TEST_OUTPUT_DIR/Parentodo-integration.xcresult"
  XCRESULT_UI="$TEST_OUTPUT_DIR/Parentodo-ui.xcresult"
  COVERAGE_SUMMARY_PATH="$TEST_OUTPUT_DIR/coverage-summary.json"
  rm -rf "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION" "$XCRESULT_UI"
  rm -f "$COVERAGE_SUMMARY_PATH"
  : > "$BUILD_LOG"  # truncate (all passes will append)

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
      if grep -qE '(@Test\b|func[[:space:]]+test[A-Z_])' "$file" 2>/dev/null \
         && ! grep -qE '^[[:space:]]*(final[[:space:]]+class|class|struct)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*Tests?\b' "$file"; then
        VIOLATIONS+=("A: $file — has test functions but no top-level \`struct/class <Name>Tests\` suite")
      fi
    done < <(find "$INTEGRATION_DIR" -type f -name '*.swift' -print0 2>/dev/null)
  fi
  while IFS= read -r file; do
    VIOLATIONS+=("B: $file — references emulator helpers from outside Integration/")
  done < <(
    grep -rlE --include='*.swift' '(EmulatorSetup|\.useEmulator\()' \
      "$IOS_DIR/ParentodoTests" 2>/dev/null \
      | grep -v "^${INTEGRATION_DIR}/" || true
  )
  if [ "${#VIOLATIONS[@]}" -gt 0 ]; then
    log "ERROR: Integration test convention violations — would leak into unit pass and trigger MainActor/Firestore deadlock:"
    for v in "${VIOLATIONS[@]}"; do log "  $v"; done
    log "See parentodo-ios/CLAUDE.md → '통합 테스트 네이밍 컨벤션' for rules."
    exit 1
  fi

  # Run a single xcodebuild test pass with filter flags.
  # Args: <label> <xcresult-path> <coverage-YES|NO> <filter-flag>...
  run_test_pass() {
    local label="$1"
    local xcresult="$2"
    local coverage="$3"
    shift 3
    local filter_flags=("$@")

    log "Running $label tests (timeout: ${TEST_TIMEOUT}s)..."
    local pass_start
    pass_start=$(date +%s)

    local signing_flags=(CODE_SIGN_IDENTITY=-)

    local status_file pid_file
    status_file=$(mktemp "/tmp/parentodo-${label}-xcodebuild-status.XXXXXX")
    pid_file=$(mktemp "/tmp/parentodo-${label}-xcodebuild-pid.XXXXXX")
    rm -f "$status_file"

    (
      set +e
      xcodebuild test \
        -project "$IOS_DIR/Parentodo.xcodeproj" \
        -scheme Parentodo \
        -testPlan Parentodo \
        -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
        -derivedDataPath "$DERIVED_DATA_PATH" \
        -enableCodeCoverage "$coverage" \
        -resultBundlePath "$xcresult" \
        "${filter_flags[@]}" \
        "${signing_flags[@]}" \
        2>&1 &
      local xcodebuild_pid=$!
      echo "$xcodebuild_pid" > "$pid_file"
      wait "$xcodebuild_pid"
      echo "$?" > "$status_file"
    ) | tee -a "$BUILD_LOG" | while IFS= read -r line; do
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

    # Watchdog: kill xcodebuild if stuck beyond timeout. The xcodebuild
    # status is captured explicitly instead of trusting the log-filtering
    # pipeline status; otherwise a clean EOF from `while read` can trip
    # `set -euo pipefail` after a successful "** TEST SUCCEEDED **".
    (
      sleep "$TEST_TIMEOUT"
      local xcode_pid=""
      xcode_pid=$(cat "$pid_file" 2>/dev/null || true)
      if kill -0 "$xcode_pid" 2>/dev/null; then
        echo ""
        echo "$LOG_PREFIX $(date '+%H:%M:%S') TIMEOUT: $label tests stuck for ${TEST_TIMEOUT}s!"
        echo "$LOG_PREFIX Last activity in build log:"
        tail -5 "$BUILD_LOG"
        kill "$xcode_pid" 2>/dev/null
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

    local pass_end
    pass_end=$(date +%s)
    if [ "$pipe_exit" -eq 0 ]; then
      log "$label tests passed ($((pass_end - pass_start))s)"
      return 0
    else
      log "$label tests FAILED ($((pass_end - pass_start))s) — last $FAIL_TAIL lines:"
      tail -"$FAIL_TAIL" "$BUILD_LOG"
      return 1
    fi
  }

  # Build filter flag arrays: skip integration suites for unit pass,
  # only integration suites for integration pass.
  SKIP_INTEGRATION_FLAGS=()
  ONLY_INTEGRATION_FLAGS=()
  for suite in "${INTEGRATION_SUITES[@]}"; do
    SKIP_INTEGRATION_FLAGS+=("-skip-testing:ParentodoTests/${suite}")
    ONLY_INTEGRATION_FLAGS+=("-only-testing:ParentodoTests/${suite}")
  done

  # Pass 1: Unit tests. Coverage=YES, measures unit coverage %.
  #
  # `-parallel-testing-enabled NO` is also load-bearing for unit tests because
  # Swift Testing can run suites that mutate RescheduleCoordinator process-wide
  # notification state concurrently. Those tests intentionally verify a
  # process-wide invariant, so cross-suite interleaving turns deterministic
  # assertions into order-dependent failures.
  if ! run_test_pass "unit" "$XCRESULT_UNIT" YES \
        "${SKIP_INTEGRATION_FLAGS[@]}" \
        "-skip-testing:ParentodoUITests" \
        "-parallel-testing-enabled" "NO"; then
    exit 1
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
  if ! run_test_pass "integration" "$XCRESULT_INTEGRATION" YES \
        "${ONLY_INTEGRATION_FLAGS[@]}" \
        "-parallel-testing-enabled" "NO"; then
    exit 1
  fi

  # Before Pass 3: wipe the emulator's Firestore documents + Auth accounts via
  # the emulator REST API. We explicitly do NOT restart the emulator process:
  # `kill` is asynchronous, Firebase CLI spawns multiple child processes on
  # separate ports, and port-open checks during teardown are unreliable — a
  # zombie emulator's ports can stay open for seconds while the JVM dies.
  # Data wipe via REST is 2 curl calls and gives the same deterministic blank
  # slate (no Firestore docs, no Auth accounts) without the teardown race.
  # See EmulatorSetup.clearFirestore/clearAuth — we mirror those REST paths.
  FIRESTORE_WIPE_URL="http://127.0.0.1:8080/emulator/v1/projects/parentodo-4e4c6/databases/(default)/documents"
  AUTH_WIPE_URL="http://127.0.0.1:9099/emulator/v1/projects/parentodo-4e4c6/accounts"
  log "Wiping emulator data (Firestore + Auth) for UI pass..."
  if ! curl -fsS -X DELETE "$FIRESTORE_WIPE_URL" > /dev/null; then
    log "ERROR: Failed to wipe Firestore emulator at $FIRESTORE_WIPE_URL"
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
    xcrun simctl boot "$SIMULATOR_ID" >/dev/null 2>&1 || true
    if ! xcrun simctl keychain "$SIMULATOR_ID" reset >/dev/null 2>&1; then
      log "WARN: Could not reset simulator Keychain; continuing with --resetAuth app launch argument"
    fi
  fi

  if ! run_test_pass "ui" "$XCRESULT_UI" NO \
        "-only-testing:ParentodoUITests" \
        "-parallel-testing-enabled" "NO"; then
    exit 1
  fi

  # ── Step 2: Check code coverage ──────────────────────────────────────────
  if [ -d "$XCRESULT_UNIT" ] && [ -d "$XCRESULT_INTEGRATION" ]; then
    log "Checking code coverage (minimum: ${MIN_COVERAGE}%)..."

    # Aggregate coverage across unit + integration xcresults. Different passes
    # exercise different file subsets (unit → ViewModels/Models, integration →
    # Repositories via Firestore emulator), so unit-only measurement
    # systematically under-reports the project's real test coverage.
    #
    # Per-file MAX semantics: for each source file, use the highest
    # coveredLines observed across passes. This is a slight UNDER-estimate of
    # the true union (if unit hits lines 1-10 and integration hits 5-15, the
    # real union is 15 lines, but MAX is 10). Line-level merging would require
    # `xccov view --archive --file` for every file — overkill here.
    # View files are excluded: SwiftUI body code inflates line counts with
    # little unit-test value. UI pass is excluded too (same reason — mostly
    # View coverage that we already filter out).
    if ! COVERAGE=$(python3 -c "
import sys, json, math, subprocess
VIEW_DIRS = ('/Views/', '/FeltDollViews.swift', '/SharedComponents.swift', 'ParentodoApp.swift', 'ObjCExceptionCatcher.m', 'AppleSignInCoordinator.swift')
file_coverage = {}
for xcresult in sys.argv[1:]:
    out = subprocess.check_output(
        ['xcrun', 'xccov', 'view', '--report', '--json', xcresult],
        text=True
    )
    data = json.loads(out)
    if not any(t.get('name') == 'Parentodo.app' for t in data.get('targets', [])):
        raise RuntimeError(f'Parentodo.app coverage target missing from {xcresult}')
    for t in data.get('targets', []):
        if t['name'] != 'Parentodo.app':
            continue
        for f in t.get('files', []):
            path = f.get('path', '') or f.get('name', '')
            if any(v in path for v in VIEW_DIRS):
                continue
            covered = f.get('coveredLines', 0)
            total = f.get('executableLines', 0)
            try:
                covered = float(covered)
                total = float(total)
            except (TypeError, ValueError):
                raise RuntimeError(f'Non-numeric coverage values in {xcresult}: {path}')
            if not math.isfinite(covered) or not math.isfinite(total) or covered < 0 or total < 0 or covered > total:
                raise RuntimeError(f'Invalid coverage values in {xcresult}: {path}')
            prev = file_coverage.get(path, (0, 0))
            file_coverage[path] = (max(prev[0], covered), max(prev[1], total))
total_covered = sum(c for c, _ in file_coverage.values())
total_total = sum(t for _, t in file_coverage.values())
if total_total > 0:
    print(f'{total_covered / total_total * 100:.1f}')
else:
    print('0.0')
" "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION"); then
      log "ERROR: could not calculate finite coverage from unit and integration xcresults"
      exit 1
    fi

    log "Coverage: ${COVERAGE}% (minimum: ${MIN_COVERAGE}%, merged unit+integration)"

    if ! COVERAGE_GATE_RESULT=$(python3 - "$COVERAGE" "$MIN_COVERAGE" "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION" "$COVERAGE_SUMMARY_PATH" <<'PYEOF'
import json
import math
import os
import sys
import tempfile

coverage_raw, minimum_raw, unit_xcresult, integration_xcresult, summary_path = sys.argv[1:]

def parse_percent(raw, label):
    try:
        value = float(raw)
    except (TypeError, ValueError):
        raise ValueError(f"{label} is not a number: {raw!r}")
    if not math.isfinite(value) or not 0.0 <= value <= 100.0:
        raise ValueError(f"{label} must be finite and between 0 and 100: {raw!r}")
    return value

try:
    coverage = parse_percent(coverage_raw, "coverage_percent")
    minimum = parse_percent(minimum_raw, "minimum_percent")
except ValueError as error:
    print(f"invalid:{error}")
    sys.exit(0)

if coverage < minimum:
    print("below")
    sys.exit(0)

canonical_results = []
for result_path, label in (
    (unit_xcresult, "unit_xcresult"),
    (integration_xcresult, "integration_xcresult"),
):
    if not os.path.isabs(result_path) or not os.path.isdir(result_path):
        print(f"invalid:{label} must be an existing absolute path")
        sys.exit(0)
    canonical_path = os.path.realpath(result_path)
    if canonical_path != result_path:
        print(f"invalid:{label} must be canonical")
        sys.exit(0)
    canonical_results.append(canonical_path)

if not os.path.isabs(summary_path):
    print("invalid:coverage summary path must be absolute")
    sys.exit(0)

payload = {
    "schema_version": 1,
    "coverage_percent": coverage,
    "minimum_percent": minimum,
    "unit_xcresult": canonical_results[0],
    "integration_xcresult": canonical_results[1],
    "status": "passed",
}
output_dir = os.path.dirname(summary_path)
temporary_path = None
try:
    file_descriptor, temporary_path = tempfile.mkstemp(
        prefix=".coverage-summary.",
        dir=output_dir,
    )
    os.fchmod(file_descriptor, 0o600)
    with os.fdopen(file_descriptor, "w", encoding="utf-8") as output:
        json.dump(payload, output, indent=2)
        output.write("\n")
        output.flush()
        os.fsync(output.fileno())
    os.replace(temporary_path, summary_path)
except OSError as error:
    print(f"invalid:could not atomically write coverage summary: {error}")
    sys.exit(0)
finally:
    if temporary_path and os.path.exists(temporary_path):
        os.unlink(temporary_path)

print("passed")
PYEOF
); then
      log "ERROR: coverage summary validation failed"
      exit 1
    fi
    case "$COVERAGE_GATE_RESULT" in
      passed)
        log "Coverage check passed"
        ;;
      below)
        log "FAILED: Coverage ${COVERAGE}% is below minimum ${MIN_COVERAGE}%"
        exit 1
        ;;
      invalid:*)
        log "ERROR: invalid coverage result: ${COVERAGE_GATE_RESULT#invalid:}"
        exit 1
        ;;
      *)
        log "ERROR: unexpected coverage validation result: $COVERAGE_GATE_RESULT"
        exit 1
        ;;
    esac
  else
    log "ERROR: Unit and integration xcresult bundles are both required for coverage"
    exit 1
  fi

  # Clean test bundle artifacts from app to prevent launch crashes.
  # xcodebuild test embeds ParentodoTests.xctest in PlugIns/, but a subsequent
  # incremental build won't remove it — causing the app to crash on launch
  # when it tries to load the missing test bundle.
  log "Cleaning test artifacts from app bundle..."
  find "$DERIVED_DATA_PATH/Build/Products" \
    -type d -path "*/Parentodo.app/PlugIns/*.xctest" -prune -exec rm -rf {} + 2>/dev/null || true
else
  log "Skipping tests and coverage check (--skip-tests)"
fi

# ── Step 3: Build ───────────────────────────────────────────────────────────
BUILD_START=$(date +%s)

if [ "$DEVICE" = true ]; then
  # Build for connected USB device
  log "Detecting connected device..."
  DEVICE_LIST=$(xcrun xctrace list devices 2>&1)
  DEVICE_ID=$(echo "$DEVICE_LIST" | grep -E '^\w.+\([0-9]+\.\d' | grep -oE '\(([0-9A-F-]+)\)$' | tr -d '()' | head -1)
  if [ -z "$DEVICE_ID" ]; then
    log "ERROR: No USB device connected. Connect an iPhone and try again."
    exit 1
  fi
  DEVICE_NAME=$(echo "$DEVICE_LIST" | grep "$DEVICE_ID" | sed "s/ (.*//")
  log "Found device: $DEVICE_NAME ($DEVICE_ID)"

  # Load DEVELOPMENT_TEAM from .env
  if [ -f "$IOS_DIR/.env" ]; then
    TEAM=$(grep DEVELOPMENT_TEAM "$IOS_DIR/.env" | cut -d= -f2)
  fi
  if [ -z "${TEAM:-}" ]; then
    log "ERROR: DEVELOPMENT_TEAM not found in parentodo-ios/.env"
    exit 1
  fi

  log "Building for device..."
  if xcodebuild build \
    -project Parentodo.xcodeproj \
    -scheme Parentodo \
    -destination "id=$DEVICE_ID" \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$TEAM" \
    CODE_SIGN_STYLE=Automatic \
    'PROVISIONING_PROFILE_SPECIFIER=' \
    CODE_SIGN_IDENTITY='Apple Development' \
    -quiet \
    >> "$BUILD_LOG" 2>&1; then
    BUILD_END=$(date +%s)
    log "Build succeeded ($((BUILD_END - BUILD_START))s)"
  else
    BUILD_END=$(date +%s)
    log "Build FAILED ($((BUILD_END - BUILD_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi

  # Find the built .app in this invocation's canonical DerivedData.
  APP_PATH="$DERIVED_DATA_PATH/Build/Products/Debug-iphoneos/Parentodo.app"
  if [ ! -d "$APP_PATH" ]; then
    log "ERROR: Could not find Parentodo.app in canonical DerivedData"
    exit 1
  fi

  log "Installing on $DEVICE_NAME..."
  xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH" 2>&1

  log "Launching app..."
  if ! xcrun devicectl device process launch --device "$DEVICE_ID" com.2pac.parentodo.dev 2>&1; then
    log "ERROR: App installation succeeded but device launch failed"
    exit 1
  fi

  log "App running on $DEVICE_NAME"

else
  # Build for simulator, install, and launch
  log "Building for simulator..."
  if xcodebuild build \
    -project Parentodo.xcodeproj \
    -scheme Parentodo \
    -sdk iphonesimulator \
    -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
    -configuration Debug \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    CODE_SIGN_IDENTITY=- \
    -quiet \
    >> "$BUILD_LOG" 2>&1; then
    BUILD_END=$(date +%s)
    log "Build succeeded ($((BUILD_END - BUILD_START))s)"
  else
    BUILD_END=$(date +%s)
    log "Build FAILED ($((BUILD_END - BUILD_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi

  # Find the built .app in this invocation's canonical DerivedData.
  APP_PATH="$DERIVED_DATA_PATH/Build/Products/Debug-iphonesimulator/Parentodo.app"
  if [ ! -d "$APP_PATH" ]; then
    log "ERROR: Could not find Parentodo.app in canonical DerivedData"
    exit 1
  fi

  # Boot simulator, install, and launch
  log "Booting simulator $SIMULATOR_ID..."
  xcrun simctl boot "$SIMULATOR_ID" 2>/dev/null || true
  if ! open -a Simulator; then
    log "Simulator GUI is unavailable; continuing with the owned simulator via simctl"
  fi

  log "Installing app..."
  xcrun simctl install "$SIMULATOR_ID" "$APP_PATH"

  log "Launching app..."
  xcrun simctl launch "$SIMULATOR_ID" com.2pac.parentodo.dev

  log "App running in simulator"

  # Accessibility audit: check for missing identifiers on interactive elements
  AUDIT_SCRIPT="$IOS_DIR/scripts/accessibility-audit.sh"
  if [ -x "$AUDIT_SCRIPT" ]; then
    sleep 3  # Wait for app to render initial screen
    log "Running accessibility audit..."
    SRCROOT="$IOS_DIR" "$AUDIT_SCRIPT" --udid "$SIMULATOR_ID" || true  # Never fail the build
  fi

fi

log "Done."
