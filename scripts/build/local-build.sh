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
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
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
LOCAL_BUILD_ARGS=("$@")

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

if [ "$CLEAN_ONLY" = false ] && { [ "$DEVICE" = false ] || [ "$SKIP_TESTS" = false ]; }; then
  SIMULATOR_ID="$(node "$SCRIPT_DIR/ui-test-simulator.js" select "$SIMULATOR_ID")" || exit 2
  export PARENTODO_SIMULATOR_ID="$SIMULATOR_ID"
fi
if [[ -z "${BUILD_SLOT:-}" && "${PARENTODO_BUILD_NO_SLOT:-0}" != "1" ]]; then
  exec "$SCRIPT_DIR/build-slot.sh" run --keep-derived-data -- "$SCRIPT_DIR/local-build.sh" ${LOCAL_BUILD_ARGS[@]+"${LOCAL_BUILD_ARGS[@]}"}
fi

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }

# shellcheck source=scripts/dev/emulator-lib.sh
source "$SCRIPT_DIR/../dev/emulator-lib.sh"
EMU_PORT_OFFSET="${EMU_PORT_OFFSET:-0}"
EMU_AUTH_PORT="${EMU_AUTH_PORT:-9099}"
EMU_FIRESTORE_PORT="${EMU_FIRESTORE_PORT:-8080}"
EMU_FUNCTIONS_PORT="${EMU_FUNCTIONS_PORT:-5001}"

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
# ── Step 0a: Preflight doctor (environment checks) ──────────────────────────
# Runs BEFORE DerivedData cleanup so a refusal aborts without side effects.
# Skip with --skip-preflight (strongly discouraged).
if [ "$SKIP_PREFLIGHT" = false ] && [ "$CLEAN_ONLY" = false ]; then
  if ! create_preflight_handoff; then
    exit 1
  fi
  log "Running preflight-doctor..."
  if PREFLIGHT_DD_HANDOFF_PATH="$PREFLIGHT_DD_HANDOFF" "$SCRIPT_DIR/../verify/preflight-doctor.sh"; then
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

# ── Step 0b: Firestore rules suite ──────────────────────────────────────────
# The app's integration lane runs against a permissive emulator, so a client write
# that violates firestore.rules never fails there. This runs the rules suite on
# offset ports and is the only place the two halves meet.
if [ "$SKIP_TESTS" = false ] && [ "$CLEAN_ONLY" = false ]; then
  log "Running Firestore rules suite..."
  if "$SCRIPT_DIR/../verify/run-rules-suite.sh"; then
    log "Firestore rules suite passed."
  else
    log "ERROR: Firestore rules suite FAILED. See the output above." >&2
    exit 1
  fi
fi

# ── Step 0c: Cloud Functions unit tests ────────────────────────────────────────
# No release gate runs these, so a functions regression stays invisible until the
# deploy itself. They take about a second.
if [ "$SKIP_TESTS" = false ] && [ "$CLEAN_ONLY" = false ]; then
  log "Running Cloud Functions tests..."
  if (cd "$REPO_DIR/functions" && npm test --silent); then
    log "Cloud Functions tests passed."
  else
    log "ERROR: Cloud Functions tests FAILED." >&2
    exit 1
  fi
fi

# XcodeGen rewrites Parentodo.xcodeproj on every run, and a new project.pbxproj mtime
# invalidates Xcode's cached build description (measured: +8.4 s on the next build).
# Regenerate only when project.yml, the xcodegen version, or the SET of project files
# changed. Build outputs and the generated project are excluded from the file set.
xcodegen_signature() {
  (
    cd "$IOS_DIR" || exit 1
    find . \
      \( -name '*.xcodeproj' -o -name build -o -name .derivedData -o -name .build \) -prune \
      -o -type f -print 2>/dev/null
    shasum project.yml 2>/dev/null
    xcodegen --version 2>/dev/null
  ) | LC_ALL=C sort | shasum | cut -d' ' -f1
}

# The plist is gitignored, so a fresh worktree starts without it. xcodegen snapshots
# resources at generate time; generating before the copy produces a project that never
# bundles it, and the app then crashes at launch with FirebaseCore I-COR000003.
require_google_service_plist() {
  local plist="$IOS_DIR/Parentodo/Resources/GoogleService-Info.plist"
  if [ -f "$plist" ]; then
    return 0
  fi
  log "ERROR: missing $plist" >&2
  log "Copy it from the primary checkout before building; copying it later cannot fix an already generated project." >&2
  exit 1
}

assert_generated_project_references_plist() {
  local pbxproj="$IOS_DIR/Parentodo.xcodeproj/project.pbxproj"
  [ -f "$pbxproj" ] || return 0
  if grep -q 'GoogleService-Info.plist' "$pbxproj"; then
    return 0
  fi
  log "ERROR: generated project does not reference GoogleService-Info.plist" >&2
  log "Delete Parentodo.xcodeproj and run this script again once the plist is in place." >&2
  exit 1
}

regenerate_project_if_stale() {
  local pbxproj="$IOS_DIR/Parentodo.xcodeproj/project.pbxproj"
  local stamp="$DERIVED_DATA_PATH/.xcodegen.signature"
  local signature
  signature="$(xcodegen_signature || true)"
  if [ -n "$signature" ] && [ -f "$pbxproj" ] && [ -f "$stamp" ] \
     && [ "$(cat "$stamp" 2>/dev/null)" = "$signature" ]; then
    log "Xcode project matches project.yml and the project file set; skipping xcodegen"
    return 0
  fi
  log "Regenerating Xcode project..."
  (cd "$IOS_DIR" && xcodegen generate)
  assert_generated_project_references_plist
  if [ -n "$signature" ]; then
    printf '%s\n' "$signature" > "$stamp"
  fi
}

require_google_service_plist
regenerate_project_if_stale

# ── Step 1: Run tests (sourced from scripts/build/lib/test-passes.sh) ─────────────
if [ "$DEVICE" = false ] || [ "$SKIP_TESTS" = false ]; then
  bash "$SCRIPT_DIR/sim-guard.sh" prepare "$SIMULATOR_ID"
fi
source "$SCRIPT_DIR/lib/test-passes.sh"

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
  node "$SCRIPT_DIR/../tools/validate-siri-artifact.js" "$APP_PATH" | tee "$DERIVED_DATA_PATH/siri-artifact-receipt.json"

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
  node "$SCRIPT_DIR/../tools/validate-siri-artifact.js" "$APP_PATH" | tee "$DERIVED_DATA_PATH/siri-artifact-receipt.json"

  # Boot simulator, install, and launch
  log "Booting simulator $SIMULATOR_ID..."
  bash "$SCRIPT_DIR/sim-guard.sh" boot "$SIMULATOR_ID" || true
  if ! bash "$SCRIPT_DIR/open-simulator-gui.sh" >/dev/null; then
    log "Simulator GUI is unavailable; continuing with the owned simulator via simctl"
  fi

  log "Installing app..."
  xcrun simctl install "$SIMULATOR_ID" "$APP_PATH"

  log "Launching app..."
  xcrun simctl launch "$SIMULATOR_ID" com.2pac.parentodo.dev

  log "App running in simulator"

  # Accessibility audit: check for missing identifiers on interactive elements.
  # Exit 5 (no drawn frame) and exit 6 (no interactive element) mean the scan raced
  # the first render. Retry once after a relaunch; a second one fails the gate.
  # Exit 7 (missing identifiers) is deterministic, so it fails immediately.
  AUDIT_SCRIPT="$IOS_DIR/scripts/accessibility-audit.sh"
  if [ ! -x "$AUDIT_SCRIPT" ]; then
    log "ERROR: accessibility audit did not run: $AUDIT_SCRIPT is missing or not executable. Restore it and run: chmod +x parentodo-ios/scripts/accessibility-audit.sh" >&2
    exit 1
  fi
  AUDIT_RETRY_STATUS=0
  run_accessibility_audit() {
    local audit_status=0
    AUDIT_OUTPUT="$(SRCROOT="$IOS_DIR" "$AUDIT_SCRIPT" --udid "$SIMULATOR_ID" 2>&1)" || audit_status=$?
    printf '%s\n' "$AUDIT_OUTPUT"
    case "$audit_status" in
      0) return 0 ;;
      5|6) AUDIT_RETRY_STATUS="$audit_status"; return 1 ;;  # nothing rendered yet: retry once after a relaunch
      7)
        log "ERROR: accessibility audit FAILED (exit 7): interactive elements are missing accessibilityIdentifier. Add an identifier to each control listed above." >&2
        exit 1
        ;;
      *)
        log "ERROR: accessibility audit did not run (exit $audit_status); identifiers were not checked. Fix the one-line reason above and retry." >&2
        exit 1
        ;;
    esac
  }

  sleep 3  # Wait for app to render initial screen
  log "Running accessibility audit..."
  if ! run_accessibility_audit; then
    log "Accessibility scan found nothing to check yet (exit $AUDIT_RETRY_STATUS); waiting for the first frame and relaunching the app"
    sleep 5
    xcrun simctl terminate "$SIMULATOR_ID" com.2pac.parentodo.dev >/dev/null 2>&1 || true
    xcrun simctl launch "$SIMULATOR_ID" com.2pac.parentodo.dev >/dev/null 2>&1 \
      || log "WARN: app relaunch for the accessibility audit failed"
    sleep 5
    log "Re-running accessibility audit..."
    if ! run_accessibility_audit; then
      log "ERROR: accessibility audit found no rendered interactive element in both scans (exit $AUDIT_RETRY_STATUS); the app did not draw its UI. Check the simulator screen and app log, then retry." >&2
      exit 1
    fi
  fi

fi

log "Done."
