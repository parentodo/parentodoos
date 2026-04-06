#!/bin/bash
# Local build script for Parentodo iOS.
#
# Usage:
#   ./scripts/local-build.sh              # test + coverage check + build + run in simulator
#   ./scripts/local-build.sh --device      # build + install on connected USB device
#   ./scripts/local-build.sh --deploy dev  # test + coverage check + build + TestFlight (dev)
#   ./scripts/local-build.sh --deploy prod # test + coverage check + build + TestFlight (prod)
#   ./scripts/local-build.sh --skip-tests  # build without tests/coverage
#   ./scripts/local-build.sh --min-coverage 50  # override minimum coverage (default: 80)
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
MIN_COVERAGE=80
CLEAN=false
CLEAN_ONLY=false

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
      echo "  --min-coverage N   Minimum coverage percentage (default: 80)"
      echo "  --clean            Clean stale DerivedData before building"
      echo "  --clean-only       Just clean stale data, no build"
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

BUILD_LOG="/tmp/parentodo-build.log"
FAIL_TAIL=30  # lines to show on failure
STARTED_EMULATORS=false
EMU_PID_FILE="/tmp/parentodo-emulators.pid"

cd "$IOS_DIR" || { echo "$LOG_PREFIX ERROR: parentodo-ios/ not found" >&2; exit 1; }

# ── Emulator helpers ───────────────────────────────────────────────────────
emulators_running() {
  HUB=$(curl -s http://127.0.0.1:4400/emulators 2>/dev/null || true)
  echo "$HUB" | grep -q '"auth"' 2>/dev/null && echo "$HUB" | grep -q '"firestore"' 2>/dev/null
}

start_emulators() {
  if emulators_running; then
    log "Firebase emulators already running"
    return 0
  fi
  log "Starting Firebase emulators..."
  cd "$REPO_DIR"
  firebase emulators:start --only auth,firestore --project parentodo-4e4c6 > /tmp/parentodo-emulators.log 2>&1 &
  local emu_pid=$!
  echo "$emu_pid" > "$EMU_PID_FILE"
  STARTED_EMULATORS=true

  log "Waiting for emulators to be ready..."
  for i in $(seq 1 60); do
    if emulators_running; then
      log "Emulators ready (auth + firestore)"
      cd "$IOS_DIR"
      return 0
    fi
    if ! kill -0 "$emu_pid" 2>/dev/null; then
      log "ERROR: Emulator process died. Check /tmp/parentodo-emulators.log"
      cd "$IOS_DIR"
      return 1
    fi
    sleep 1
  done
  log "ERROR: Emulators did not start within 60s"
  cd "$IOS_DIR"
  return 1
}

stop_emulators() {
  if [ "$STARTED_EMULATORS" = true ] && [ -f "$EMU_PID_FILE" ]; then
    log "Stopping Firebase emulators..."
    kill "$(cat "$EMU_PID_FILE")" 2>/dev/null || true
    rm -f "$EMU_PID_FILE"
  fi
}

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
  if ! start_emulators; then
    log "WARNING: Running tests without emulators — integration tests will fail"
  fi
  trap stop_emulators EXIT

  TEST_TIMEOUT=${TEST_TIMEOUT:-300}  # 5 minutes default, override with env var
  log "Running tests (timeout: ${TEST_TIMEOUT}s)..."
  TEST_START=$(date +%s)

  XCRESULT="$IOS_DIR/build/test_output/Parentodo.xcresult"
  rm -rf "$XCRESULT"

  # Run xcodebuild without -quiet, pipe through progress filter
  xcodebuild test \
    -project "$IOS_DIR/Parentodo.xcodeproj" \
    -scheme Parentodo \
    -testPlan Parentodo \
    -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
    -enableCodeCoverage YES \
    -resultBundlePath "$XCRESULT" \
    CODE_SIGN_IDENTITY=- \
    2>&1 | tee "$BUILD_LOG" | while IFS= read -r line; do
      # Show test case start/end and errors in real-time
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
  FILTER_PID=$!

  # Watchdog: kill xcodebuild if stuck beyond timeout
  XCODE_PID=$(jobs -p | head -1)
  (
    sleep "$TEST_TIMEOUT"
    if kill -0 "$XCODE_PID" 2>/dev/null; then
      echo ""
      echo "$LOG_PREFIX $(date '+%H:%M:%S') TIMEOUT: Tests stuck for ${TEST_TIMEOUT}s!"
      echo "$LOG_PREFIX Last activity in build log:"
      tail -5 "$BUILD_LOG"
      kill "$XCODE_PID" 2>/dev/null
    fi
  ) &
  WATCHDOG_PID=$!

  # Wait for the pipeline to finish
  wait "$FILTER_PID" 2>/dev/null
  PIPE_EXIT=${PIPESTATUS[0]:-$?}

  # Clean up watchdog
  kill "$WATCHDOG_PID" 2>/dev/null; wait "$WATCHDOG_PID" 2>/dev/null || true

  TEST_END=$(date +%s)
  if [ "$PIPE_EXIT" -eq 0 ]; then
    log "Tests passed ($((TEST_END - TEST_START))s)"
  else
    log "Tests FAILED ($((TEST_END - TEST_START))s) — last $FAIL_TAIL lines:"
    tail -"$FAIL_TAIL" "$BUILD_LOG"
    exit 1
  fi

  # ── Step 2: Check code coverage ──────────────────────────────────────────
  if [ -d "$XCRESULT" ]; then
    log "Checking code coverage (minimum: ${MIN_COVERAGE}%)..."

    COVERAGE_JSON=$(xcrun xccov view --report --json "$XCRESULT" 2>/dev/null)
    # Extract coverage for the app target (Parentodo.app), excluding View files.
    # View files (SwiftUI body code) inflate line counts but add little test value.
    # Logic files (Models, ViewModels, Repositories, Navigation, App) are measured.
    COVERAGE=$(echo "$COVERAGE_JSON" | python3 -c "
import sys, json
VIEW_DIRS = ('/Views/', '/FeltDollViews.swift', '/SharedComponents.swift', 'ParentodoApp.swift', 'ObjCExceptionCatcher.m', 'AppleSignInCoordinator.swift')
data = json.load(sys.stdin)
for t in data.get('targets', []):
    if t['name'] == 'Parentodo.app':
        covered = 0
        total = 0
        for f in t.get('files', []):
            path = f.get('path', '') or f.get('name', '')
            if any(v in path for v in VIEW_DIRS):
                continue
            covered += f.get('coveredLines', 0)
            total += f.get('executableLines', 0)
        if total > 0:
            print(f'{covered / total * 100:.1f}')
        else:
            print('0.0')
        sys.exit(0)
print('0.0')
")

    log "Coverage: ${COVERAGE}% (minimum: ${MIN_COVERAGE}%)"

    # Compare as integers (bash doesn't do float comparison)
    COVERAGE_INT=${COVERAGE%.*}
    if [ "$COVERAGE_INT" -lt "$MIN_COVERAGE" ]; then
      log "FAILED: Coverage ${COVERAGE}% is below minimum ${MIN_COVERAGE}%"
      exit 1
    fi

    log "Coverage check passed"
  else
    log "Warning: No xcresult bundle found at $XCRESULT — skipping coverage check"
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
  APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphoneos -name "Parentodo.app" -maxdepth 1 2>/dev/null | head -1)
  if [ -z "$APP_PATH" ]; then
    log "ERROR: Could not find Parentodo.app in DerivedData"
    exit 1
  fi

  log "Installing on $DEVICE_NAME..."
  xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH" 2>&1

  log "Launching app..."
  xcrun devicectl device process launch --device "$DEVICE_ID" com.2pac.parentodo.dev 2>&1 || true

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

  # Find the built .app bundle
  APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator -name "Parentodo.app" -maxdepth 1 2>/dev/null | head -1)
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

elif [ "$DEPLOY" = "dev" ]; then
  log "Building and uploading to TestFlight (dev)..."
  if bundle exec fastlane dev > "$BUILD_LOG" 2>&1; then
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
  if bundle exec fastlane release > "$BUILD_LOG" 2>&1; then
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
