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
#   ./scripts/local-build.sh --phase ui     # only these steps: rules,functions,unit,integration,ui,app
#   ./scripts/local-build.sh --no-skip      # run the render suites even when their inputs are unchanged (felt scroll test stays off unless PARENTODO_FELT_SCROLL=1)
#   ./scripts/local-build.sh --gate         # full merge gate: also runs the merge-gate=only replay rows (the anchor graph shards the unit pass leaves out; it runs every 16th), when GATE_ANCHOR_REPLAY_PASS below is on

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
EMULATOR_CLEANUP_ARMED=false

# ── Parse arguments ──────────────────────────────────────────────────────────
DEVICE=false
export MERGE_GATE=false  # preflight-doctor.sh, run-checks.sh and the stamps read it, also in a --gate run by hand
# The one switch of the merge gate's anchor shards (the merge-gate=only row FormalAnchorGraphReplayRest of
# build/replay-suites.txt, the only merge-gate row): on or off. Owner order 2026-11-26: off while v1 ships without
# Guides; every --gate run prints that it is off. The anchor tests, fixtures and model stay, the unit pass keeps its
# every-16th anchor shards, and the nightly replays run the row either way.
GATE_ANCHOR_REPLAY_PASS=off
SKIP_TESTS=false
MIN_COVERAGE=80  # Merged unit + integration coverage
CLEAN=false
CLEAN_ONLY=false
SKIP_PREFLIGHT=false
PHASE_LIST=""
# Set by --formal-checked-by-gate only, never from the environment (lib/formal-step.sh, review r9b F1).
FORMAL_CHECKED_BY_GATE=false
RENDER_NO_SKIP=false
[ "${PARENTODO_RENDER_NO_SKIP:-0}" = 1 ] && RENDER_NO_SKIP=true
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
    --no-skip)
      RENDER_NO_SKIP=true
      shift
      ;;
    --gate)
      MERGE_GATE=true
      shift
      ;;
    --formal-checked-by-gate)
      FORMAL_CHECKED_BY_GATE=true
      shift
      ;;
    --phase)
      PHASE_LIST="${2:?--phase needs names, e.g. --phase ui or --phase unit,integration}"
      shift 2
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
      echo "  --phase a,b        Run only these steps: rules,functions,unit,integration,ui,app"
      echo "  --gate             Full merge gate: also runs the merge-gate=only rows of build/replay-suites.txt"
      echo "                     (the anchor graph shards the unit pass leaves out; it runs every 16th) when"
      echo "                     GATE_ANCHOR_REPLAY_PASS in this script is on (off by owner order 2026-11-26)"
      echo "  --formal-checked-by-gate  The full merge gate's line only: its --gate step ran formal-scheduler/check.sh"
      echo "                     on this tree, so the unit phase does not run it again"
      echo "  --no-skip          Run the render suites although their inputs match the last pass"
      echo "                     (same as PARENTODO_RENDER_NO_SKIP=1). The felt scroll test is OFF by"
      echo "                     owner decision (2026-11-22); PARENTODO_FELT_SCROLL=1 turns it on"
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
# The merge gate's one Xcode, recorded here and pinned for every step: the privacy check of the built app refuses another.
if [ "$MERGE_GATE" = true ]; then
  DEVELOPER_DIR="$(env -u DEVELOPER_DIR xcode-select -p)" || { echo "$LOG_PREFIX ERROR: xcode-select -p failed, so the gate has no Xcode. Fix: run xcode-select -s with an installed Xcode." >&2; exit 1; }
  export DEVELOPER_DIR
  echo "$LOG_PREFIX gate Xcode: $DEVELOPER_DIR"
fi
if [ "$FORMAL_CHECKED_BY_GATE" = true ] && [ "$MERGE_GATE" != true ]; then
  echo "$LOG_PREFIX ERROR: --formal-checked-by-gate needs --gate: only the full merge gate's own step ran check.sh on this tree. Fix: drop the flag, so the unit phase judges the formal model itself" >&2
  exit 1
fi
case "$GATE_ANCHOR_REPLAY_PASS" in
  on) ;;
  off) [ "$MERGE_GATE" != true ] || echo "$LOG_PREFIX ANCHOR REPLAY PASS OFF (owner 2026-11-26, v1 without Guides): turn on with GATE_ANCHOR_REPLAY_PASS=on in scripts/build/local-build.sh" ;;
  *) echo "$LOG_PREFIX ERROR: GATE_ANCHOR_REPLAY_PASS=$GATE_ANCHOR_REPLAY_PASS in scripts/build/local-build.sh is not on or off" >&2; exit 1 ;;
esac
[ ! -f "$SCRIPT_DIR/lib"/gate-hold-check.sh ] || bash "$SCRIPT_DIR/lib"/gate-hold-check.sh || exit $?
source "$SCRIPT_DIR/build-paths.sh"
source "$SCRIPT_DIR/lib/phases.sh"
source "$SCRIPT_DIR/lib/m4-simulator.sh"
source "$SCRIPT_DIR/lib/background-jobs.sh"
source "$SCRIPT_DIR/lib/replay-pass.sh"
select_phases "$PHASE_LIST" "$SKIP_TESTS" || exit 1
# run-release-verification.rb takes coverage-summary.json as proof of a whole local build. A subset
# run deletes an older one here, because --phase app, rules or functions never reach the test passes.
if ! phases_all_selected; then rm -f "$IOS_DIR/build/test_output/coverage-summary.json"; fi

if [ "$CLEAN_ONLY" = false ] && phases_need_simulator; then
  # On the M4 only the iPhone Duo: an unset ID becomes the Duo, any other device is refused with a Fix.
  SIMULATOR_ID="$(m4_simulator local-build "$SIMULATOR_ID")" || exit 2
  SIMULATOR_ID="$(node "$SCRIPT_DIR/ui-test-simulator.js" select "$SIMULATOR_ID")" || exit 2
  export PARENTODO_SIMULATOR_ID="$SIMULATOR_ID"
fi
log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }
source "$SCRIPT_DIR/lib/xcode-project.sh"
# Before the wait for a slot, so a fresh worktree without the plist or xcodegen fails in its first second.
# --clean-only builds nothing, so it needs neither (review of 4f47cdc9, finding 1).
if [ "$CLEAN_ONLY" = false ] && { phases_need_emulators || phase_selected app; }; then xcode_build_prerequisites; fi
if [[ -z "${BUILD_SLOT:-}" && "${PARENTODO_BUILD_NO_SLOT:-0}" != "1" ]]; then
  exec "$SCRIPT_DIR/build-slot.sh" run --keep-derived-data -- "$SCRIPT_DIR/local-build.sh" ${LOCAL_BUILD_ARGS[@]+"${LOCAL_BUILD_ARGS[@]}"}
fi

# shellcheck source=scripts/dev/emulator-lib.sh
source "$SCRIPT_DIR/../dev/emulator-lib.sh"
EMU_PORT_OFFSET="${EMU_PORT_OFFSET:-0}"
EMU_AUTH_PORT="${EMU_AUTH_PORT:-9099}"
EMU_FIRESTORE_PORT="${EMU_FIRESTORE_PORT:-8080}"
EMU_FUNCTIONS_PORT="${EMU_FUNCTIONS_PORT:-5001}"

# Set once DerivedData is chosen: a slot's DerivedData belongs to this run alone. PARENTODO_BUILD_LOG overrides it.
BUILD_LOG="${PARENTODO_BUILD_LOG:-}"
FAIL_TAIL=30  # lines to show on failure
# A log of its own for each suite and test pass, next to BUILD_LOG.
pass_log() { printf '%s-%s.log\n' "${BUILD_LOG%.log}" "$1"; }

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

# macOS /bin/bash 3.2 under set -e enters this trap with $? = 0 after a set -u death, and the trap's status becomes the
# exit status (#139), so only a run that set LOCAL_BUILD_DONE may end 0.
LOCAL_BUILD_DONE=false
cleanup_local_build() {
  local exit_status=$?
  if [ "$exit_status" -eq 0 ] && [ "$LOCAL_BUILD_DONE" != true ]; then
    log "ERROR: local-build.sh stopped before its last step (the shell's error is above), so the run fails."
    exit_status=1
  fi
  bg_stop_all
  replay_release_simulators
  if [ "$EMULATOR_CLEANUP_ARMED" = true ]; then
    cleanup_emulators || true  # green-ok: exit-trap cleanup; the build's own exit status is returned below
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
[ "$CLEAN_ONLY" = true ] || fail_early_probes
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
  LOCAL_BUILD_DONE=true
  exit 0
fi
if ! select_derived_data_path; then
  exit 1
fi

if [ "$CLEAN" = true ]; then
  log "Cleaning stale DerivedData before build..."
  "$SCRIPT_DIR/clean-derived-data.sh" --force
fi
# A slot keeps its DerivedData, and gate-stamp.sh skips the [Lint] SwiftLint and [Arch] Detect Test-Only Symbols build
# phases on a gate-<name>.stamp there. The merge gate removes the stamps, so the phases run and write them again.
if [ "$MERGE_GATE" = true ]; then
  remove_gate_stamps "$DERIVED_DATA_PATH"
  log "Merge gate: removed the gate-stamp.sh stamps, so the SwiftLint and test-only symbol phases run"
fi
BUILD_LOG="${BUILD_LOG:-$DERIVED_DATA_PATH/logs/local-build.log}"
mkdir -p "$(dirname "$BUILD_LOG")"
log "Logs: $BUILD_LOG (builds); $(pass_log '<suite>') for rules, functions, unit, replay-<row>, integration, ui"

if phases_need_simulator; then
  if [[ ! "$SIMULATOR_ID" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; then
    log "ERROR: set PARENTODO_SIMULATOR_ID to a caller-owned simulator UDID"
    exit 1
  fi
fi

# ── Step 0b: Firestore rules suite and Cloud Functions unit tests ───────────
# Both run in the background beside the iOS work, each into its own log; bg_check fails the build
# with the log tail at the first check after one fails, and every exit waits for them.
# The rules suite proves each rule case directly; the integration lane only meets the
# rules through the writes the app happens to make. It runs on its own offset ports (300).
# No release gate runs the functions tests, so a functions regression stays invisible until the deploy itself. They are
# git-hook check 50, whose --all runs every unit test file once (the npm test set) under the read tracer and also fails
# when scripts/verify/functions-test-deps.txt, which the git hooks select tests from, misses a path a test reads
# (functions-test-deps.js --check). Outside the merge gate (MERGE_GATE=true reads no pass), a pass of --all on this
# tree is not run again through run-checks.sh; a --staged or --range pass, which ran only the selected tests, never counts.
source "$SCRIPT_DIR/lib/functions-deps.sh"
# An install for another package-lock.json ran these tests on its old deps, while the gate refuses it (review of 2e8c8d06).
# A cached --all pass of check 50 is keyed by the tree, not by node_modules, so this guard runs first.
run_functions_tests() {
  if functions_deps_stale "$REPO_DIR/functions/node_modules" "$REPO_DIR/functions/package-lock.json"; then
    echo "ERROR: $FUNCTIONS_DEPS_STALE" >&2
    return 1
  fi
  "$SCRIPT_DIR/../verify/run-checks.sh" --all --only 50-functions-tests
}
phase_selected rules && bg_start "Firestore rules suite" "$(pass_log rules)" "$SCRIPT_DIR/../verify/run-rules-suite.sh"
phase_selected functions && bg_start "Cloud Functions tests" "$(pass_log functions)" run_functions_tests

finish_build() {
  bg_wait_all
  log "Done."
  LOCAL_BUILD_DONE=true
  exit 0
}

if ! phases_need_emulators && ! phase_selected app; then finish_build; fi
regenerate_project_if_stale
bg_check

# ── Step 1: Run tests (sourced from scripts/build/lib/test-passes.sh) ─────────────
if phases_need_simulator; then
  bash "$SCRIPT_DIR/sim-guard.sh" prepare "$SIMULATOR_ID"
fi
source "$SCRIPT_DIR/lib/test-passes.sh"
if ! phase_selected app; then finish_build; fi

# ── Step 3: Build ───────────────────────────────────────────────────────────
BUILD_START=$(date +%s)

if [ "$DEVICE" = true ]; then
  # Build for connected USB device
  log "Detecting connected device..."
  DEVICE_LIST=$(xcrun xctrace list devices 2>&1)
  DEVICE_ID=$(echo "$DEVICE_LIST" | grep -E '^\w.+\([0-9]+\.\d' | grep -oE '\(([0-9A-F-]+)\)$' | tr -d '()' | sed -n 1p)
  if [ -z "$DEVICE_ID" ]; then
    log "ERROR: No USB device connected. Connect an iPhone and try again."
    exit 1
  fi
  DEVICE_NAME=$(echo "$DEVICE_LIST" | grep -e "$DEVICE_ID" | sed "s/ (.*//")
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
  MERGE_GATE="$MERGE_GATE" node "$SCRIPT_DIR/../verify/privacy-code-scan.js" --built "$APP_PATH" || exit 1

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
  MERGE_GATE="$MERGE_GATE" node "$SCRIPT_DIR/../verify/privacy-code-scan.js" --built "$APP_PATH" || exit 1

  # Boot simulator, install, and launch
  log "Booting simulator $SIMULATOR_ID..."
  bash "$SCRIPT_DIR/sim-guard.sh" boot "$SIMULATOR_ID" || { boot_status=$?; log "ERROR: sim-guard.sh boot $SIMULATOR_ID ended with exit $boot_status (its reason is above), so the app was not installed. Fix: run scripts/build/sim-guard.sh status, shut down the simulators no build uses (scripts/build/sim-guard.sh shutdown --stale), then run the same command again."; exit 1; }
  if ! bash "$SCRIPT_DIR/open-simulator-gui.sh" >/dev/null; then
    log "Simulator GUI is unavailable; continuing with the owned simulator via simctl"
  fi

  log "Installing app..."
  xcrun simctl install "$SIMULATOR_ID" "$APP_PATH"

  log "Launching app..."
  # --resetAuth signs the app out, so the audit always scans the start screen,
  # whatever session an earlier test pass left on this simulator.
  xcrun simctl launch "$SIMULATOR_ID" com.2pac.parentodo.dev --resetAuth

  log "App running in simulator"

  # Accessibility audit: check for missing identifiers on interactive elements.
  # Exit 5 (no drawn frame), 6 (no interactive element) and 8 (the home screen still
  # owns the tree) mean the app has not drawn its first screen yet: the first launch
  # after an install took 4.5 s on the M4. Scan again until it has. Exit 7 (missing
  # identifiers) is a verdict on the app's own tree, so it fails at once.
  AUDIT_SCRIPT="$IOS_DIR/scripts/accessibility-audit.sh"
  if [ ! -x "$AUDIT_SCRIPT" ]; then
    log "ERROR: accessibility audit did not run: $AUDIT_SCRIPT is missing or not executable. Restore it and run: chmod +x parentodo-ios/scripts/accessibility-audit.sh" >&2
    exit 1
  fi
  AUDIT_ATTEMPTS="${PARENTODO_AUDIT_ATTEMPTS:-100}"
  AUDIT_RETRY_STATUS=0
  run_accessibility_audit() {
    local audit_status=0
    AUDIT_OUTPUT="$(SRCROOT="$IOS_DIR" "$AUDIT_SCRIPT" --udid "$SIMULATOR_ID" 2>&1)" || audit_status=$?
    printf '%s\n' "$AUDIT_OUTPUT"
    case "$audit_status" in
      0) return 0 ;;
      5|6|8) AUDIT_RETRY_STATUS="$audit_status"; return 1 ;;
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

  log "Running accessibility audit..."
  audit_attempt=1
  until run_accessibility_audit; do
    if [ "$audit_attempt" -ge "$AUDIT_ATTEMPTS" ]; then
      log "ERROR: accessibility audit never saw the app's own drawn screen in $AUDIT_ATTEMPTS scans (last exit $AUDIT_RETRY_STATUS); the app did not draw its UI. Check the simulator screen and app log, then retry." >&2
      exit 1
    fi
    audit_attempt=$((audit_attempt + 1))
    log "No drawn app screen yet (exit $AUDIT_RETRY_STATUS); scanning again in 2s (scan $audit_attempt of $AUDIT_ATTEMPTS)"
    sleep 2
  done

fi

finish_build
