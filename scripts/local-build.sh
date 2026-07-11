#!/bin/bash
# Local build script for Parentodo iOS.
#
# Usage:
#   ./scripts/local-build.sh              # test + coverage check + build + run in simulator
#   ./scripts/local-build.sh --device      # build + install on connected USB device
#   ./scripts/local-build.sh --deploy dev  # test + coverage check + build + TestFlight (dev)
#   ./scripts/local-build.sh --deploy prod # test + coverage check + build + TestFlight (prod)
#   ./scripts/local-build.sh --skip-tests  # build without tests/coverage
#   ./scripts/local-build.sh --min-coverage 80  # override minimum coverage (default: 80)
#   ./scripts/local-build.sh --clean        # clean stale DerivedData before building
#   ./scripts/local-build.sh --clean-only   # just clean stale data, no build

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
IOS_DIR="$REPO_DIR/parentodo-ios"
LOG_PREFIX="[local-build]"

# ── Parse arguments ──────────────────────────────────────────────────────────
DEPLOY=""
DEVICE=false
SKIP_TESTS=false
MIN_COVERAGE=80  # Merged unit + integration coverage
CLEAN=false
CLEAN_ONLY=false
SKIP_PREFLIGHT=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy)
      if [[ -z "${2:-}" ]]; then
        echo "$LOG_PREFIX ERROR: --deploy requires 'dev' or 'prod'" >&2
        exit 1
      fi
      DEPLOY="$2"
      if [[ "$DEPLOY" != "dev" && "$DEPLOY" != "prod" ]]; then
        echo "$LOG_PREFIX ERROR: --deploy must be 'dev' or 'prod' (got '$DEPLOY')" >&2
        exit 1
      fi
      shift 2
      ;;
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
      echo "Usage: $0 [--skip-tests] [--device] [--deploy dev|prod] [--min-coverage N] [--clean] [--clean-only]"
      echo ""
      echo "Options:"
      echo "  --skip-tests       Skip running tests and coverage check"
      echo "  --device           Build and install on connected USB device"
      echo "  --deploy dev       Build and upload to TestFlight (dev)"
      echo "  --deploy prod      Build and upload to TestFlight (prod)"
      echo "  --min-coverage N   Minimum merged unit + integration coverage percentage (default: $MIN_COVERAGE)"
      echo "  --clean            Clean stale DerivedData before building"
      echo "  --clean-only       Just clean stale data, no build"
      echo "  --skip-preflight   Skip the 14-check preflight-doctor (not recommended)"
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

BUILD_LOG="/tmp/parentodo-build.log"
FAIL_TAIL=30  # lines to show on failure

cd "$IOS_DIR" || { echo "$LOG_PREFIX ERROR: parentodo-ios/ not found" >&2; exit 1; }

# ── Step 0a: Preflight doctor (14 environment checks) ───────────────────────
# Runs BEFORE DerivedData cleanup so a refusal aborts without side effects.
# Skip with --skip-preflight (strongly discouraged).
if [ "$SKIP_PREFLIGHT" = false ] && [ "$CLEAN_ONLY" = false ]; then
  log "Running preflight-doctor..."
  if "$SCRIPT_DIR/preflight-doctor.sh"; then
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
  # Pick up auto-isolated DerivedData path if preflight exported one
  if [ -f /tmp/parentodo-preflight-dd-path ]; then
    PREFLIGHT_DD_PATH="$(cat /tmp/parentodo-preflight-dd-path 2>/dev/null || true)"
    if [ -n "${PREFLIGHT_DD_PATH:-}" ]; then
      export XCODEBUILD_DERIVED_DATA_PATH="$PREFLIGHT_DD_PATH"
      log "Using isolated DerivedData: $PREFLIGHT_DD_PATH"
    fi
  fi
fi

# ── Step 0: Clean stale DerivedData ─────────────────────────────────────────
if [ "$CLEAN_ONLY" = true ]; then
  log "Cleaning stale DerivedData..."
  "$SCRIPT_DIR/clean-derived-data.sh" --force
  log "Done."
  exit 0
fi

if [ "$CLEAN" = true ]; then
  log "Cleaning stale DerivedData before build..."
  "$SCRIPT_DIR/clean-derived-data.sh" --force
fi

# ── Step 1: Run tests ───────────────────────────────────────────────────────
if [ "$SKIP_TESTS" = false ]; then
  log "Regenerating Xcode project..."
  (cd "$IOS_DIR" && xcodegen generate > /dev/null 2>&1)

  # Start emulators for integration tests
  if ! start_or_reuse_emulators "$REPO_DIR"; then
    log "ERROR: Failed to start Firebase emulators — aborting"
    exit 1
  fi
  cd "$IOS_DIR"
  trap cleanup_emulators EXIT

  TEST_TIMEOUT=${TEST_TIMEOUT:-900}  # 15 minutes default per pass, override with env var

  # Tests are split into three separate xcodebuild invocations:
  #   1. Unit pass        — ParentodoTests minus Integration/ — fast, hermetic, coverage gate
  #   2. Integration pass — ParentodoTests/Integration/ only — requires emulator, fresh process
  #   3. UI pass          — ParentodoUITests — simulator-driven, needs Keychain/Firestore reset
  # Each pass is its own process → Firestore singleton + Firebase Auth Keychain
  # state is isolated → prevents MainActor/Firebase deadlock (see CLAUDE.md:
  # "통합 테스트 + 유닛 테스트 동시 실행 시 MainActor/Firebase 데드락 주의")
  # and prevents cached Auth sessions from skipping the UI-test login flow.
  XCRESULT_UNIT="$IOS_DIR/build/test_output/Parentodo-unit.xcresult"
  XCRESULT_INTEGRATION="$IOS_DIR/build/test_output/Parentodo-integration.xcresult"
  XCRESULT_UI="$IOS_DIR/build/test_output/Parentodo-ui.xcresult"
  XCRESULT="$XCRESULT_UNIT"  # canonical result for coverage gate
  rm -rf "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION" "$XCRESULT_UI"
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
    if [ "$label" = "ui" ]; then
      local team="${DEVELOPMENT_TEAM:-}"
      if [ -z "$team" ]; then
        team=$(grep '^DEVELOPMENT_TEAM=' "$IOS_DIR/.env" 2>/dev/null | head -1 | cut -d= -f2)
      fi
      if [ -z "$team" ]; then
        log "ERROR: DEVELOPMENT_TEAM is unset and absent from parentodo-ios/.env; UI Auth tests require simulator signing for Keychain access"
        return 1
      fi
      signing_flags=(
        "DEVELOPMENT_TEAM=$team"
        "CODE_SIGN_STYLE=Automatic"
        "CODE_SIGN_IDENTITY=Apple Development"
      )
    fi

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
        -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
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
  log "Resetting simulator Keychain for UI Auth pass..."
  xcrun simctl boot "iPhone 17 Pro" >/dev/null 2>&1 || true
  if ! xcrun simctl keychain booted reset >/dev/null 2>&1; then
    log "WARN: Could not reset booted simulator Keychain; continuing with --resetAuth app launch argument"
  fi

  if ! run_test_pass "ui" "$XCRESULT_UI" NO \
        "-only-testing:ParentodoUITests"; then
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
    COVERAGE=$(python3 -c "
import sys, json, subprocess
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
            prev = file_coverage.get(path, (0, 0))
            file_coverage[path] = (max(prev[0], covered), max(prev[1], total))
total_covered = sum(c for c, _ in file_coverage.values())
total_total = sum(t for _, t in file_coverage.values())
if total_total > 0:
    print(f'{total_covered / total_total * 100:.1f}')
else:
    print('0.0')
" "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION")

    log "Coverage: ${COVERAGE}% (minimum: ${MIN_COVERAGE}%, merged unit+integration)"

    # Compare as integers (bash doesn't do float comparison)
    COVERAGE_INT=${COVERAGE%.*}
    if [ "$COVERAGE_INT" -lt "$MIN_COVERAGE" ]; then
      log "FAILED: Coverage ${COVERAGE}% is below minimum ${MIN_COVERAGE}%"
      exit 1
    fi

    log "Coverage check passed"
  else
    log "ERROR: Unit and integration xcresult bundles are both required for coverage"
    exit 1
  fi

  # Clean test bundle artifacts from app to prevent launch crashes.
  # xcodebuild test embeds ParentodoTests.xctest in PlugIns/, but a subsequent
  # incremental build won't remove it — causing the app to crash on launch
  # when it tries to load the missing test bundle.
  log "Cleaning test artifacts from app bundle..."
  find ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/*/Parentodo.app/PlugIns \
    -name "*.xctest" -exec rm -rf {} + 2>/dev/null || true
else
  log "Skipping tests and coverage check (--skip-tests)"
fi

# ── Step 3: Build / Deploy ──────────────────────────────────────────────────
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
    -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$TEAM" \
    CODE_SIGN_STYLE=Automatic \
    'PROVISIONING_PROFILE_SPECIFIER=' \
    CODE_SIGN_IDENTITY='Apple Development' \
    -quiet \
    > "$BUILD_LOG" 2>&1; then
    BUILD_END=$(date +%s)
    log "Build succeeded ($((BUILD_END - BUILD_START))s)"
  else
    BUILD_END=$(date +%s)
    log "Build FAILED ($((BUILD_END - BUILD_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi

  # Find the built .app and install on device
  APP_PATH=$(ls -td ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphoneos/Parentodo.app 2>/dev/null | head -1)
  if [ -z "$APP_PATH" ]; then
    log "ERROR: Could not find Parentodo.app in DerivedData"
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

elif [ -z "$DEPLOY" ]; then
  # Build for simulator, install, and launch
  log "Building for simulator..."
  if xcodebuild build \
    -project Parentodo.xcodeproj \
    -scheme Parentodo \
    -sdk iphonesimulator \
    -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
    -configuration Debug \
    CODE_SIGN_IDENTITY=- \
    -quiet \
    > "$BUILD_LOG" 2>&1; then
    BUILD_END=$(date +%s)
    log "Build succeeded ($((BUILD_END - BUILD_START))s)"
  else
    BUILD_END=$(date +%s)
    log "Build FAILED ($((BUILD_END - BUILD_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi

  # Find the built .app bundle (ls -td picks the most recent build; find|head picks filesystem order)
  APP_PATH=$(ls -td ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app 2>/dev/null | head -1)
  if [ -z "$APP_PATH" ]; then
    log "ERROR: Could not find Parentodo.app in DerivedData"
    exit 1
  fi

  # Boot simulator, install, and launch
  log "Booting iPhone 17 Pro simulator..."
  xcrun simctl boot "iPhone 17 Pro" 2>/dev/null || true
  open -a Simulator

  log "Installing app..."
  xcrun simctl install booted "$APP_PATH"

  log "Launching app..."
  xcrun simctl launch booted com.2pac.parentodo.dev

  log "App running in simulator"

  # Accessibility audit: check for missing identifiers on interactive elements
  AUDIT_SCRIPT="$IOS_DIR/scripts/accessibility-audit.sh"
  if [ -x "$AUDIT_SCRIPT" ]; then
    sleep 3  # Wait for app to render initial screen
    log "Running accessibility audit..."
    SRCROOT="$IOS_DIR" "$AUDIT_SCRIPT" || true  # Never fail the build
  fi

elif [ "$DEPLOY" = "dev" ]; then
  log "Building and uploading to TestFlight (dev)..."
  if (cd "$IOS_DIR" && bundle exec fastlane dev skip_tests:true) > "$BUILD_LOG" 2>&1; then
    BUILD_END=$(date +%s)
    log "Dev build uploaded to TestFlight ($((BUILD_END - BUILD_START))s)"
  else
    BUILD_END=$(date +%s)
    log "Dev build FAILED ($((BUILD_END - BUILD_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi

elif [ "$DEPLOY" = "prod" ]; then
  log "Building and uploading to TestFlight (prod)..."
  if (cd "$IOS_DIR" && bundle exec fastlane release) > "$BUILD_LOG" 2>&1; then
    BUILD_END=$(date +%s)
    log "Prod build uploaded to TestFlight ($((BUILD_END - BUILD_START))s)"
  else
    BUILD_END=$(date +%s)
    log "Prod build FAILED ($((BUILD_END - BUILD_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi
fi

log "Done."
