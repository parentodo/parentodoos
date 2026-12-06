#!/bin/bash
# Local development with Firebase Emulators.
#
# Usage:
#   ./scripts/local-dev.sh              # start emulators + build + run in simulator
#   ./scripts/local-dev.sh --skip-build # start emulators only (app already built)
#   ./scripts/local-dev.sh --seed       # seed test data after emulators start
#   ./scripts/local-dev.sh --emulators-only  # start emulators, no build/launch
#   ./scripts/local-dev.sh --stop       # stop running emulators

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
IOS_DIR="$REPO_DIR/parentodo-ios"
LOG_PREFIX="[local-dev]"
SEED=false
SKIP_BUILD=false
EMULATORS_ONLY=false

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }

# shellcheck source=scripts/dev/emulator-lib.sh
source "$SCRIPT_DIR/emulator-lib.sh"
source "$REPO_DIR/scripts/build/lib/m4-simulator.sh"

# ── Parse arguments ──────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stop)
      force_stop_emulators
      exit 0
      ;;
    --seed) SEED=true; shift ;;
    --skip-build) SKIP_BUILD=true; shift ;;
    --emulators-only) EMULATORS_ONLY=true; shift ;;
    *) echo "$LOG_PREFIX Unknown option '$1'" >&2; exit 1 ;;
  esac
done

# The M4 runs only on the iPhone Duo (lib/m4-simulator.sh); elsewhere PARENTODO_SIMULATOR_ID, else an iPhone 17 Pro.
# Resolved before the emulators start, so a refused simulator starts nothing.
SIM_ID=""
if [ "$EMULATORS_ONLY" = false ]; then
  SIM_ID="$(m4_simulator local-dev "${PARENTODO_SIMULATOR_ID:-}")" || exit 2
fi

trap cleanup_emulators EXIT SIGINT SIGTERM  # exit-trap-ok: a developer launcher that judges nothing and runs until Ctrl-C; no verdict reads its exit status

# ── Step 1: Start or reuse Firebase emulators ────────────────────────────────
if ! start_or_reuse_emulators "$REPO_DIR"; then
  log "ERROR: Failed to start Firebase emulators — aborting"
  exit 1
fi

if [ "$_EMU_I_STARTED" = "false" ]; then
  log "Reusing existing Firebase emulators"
fi

# ── Step 3: Seed test data (optional) ────────────────────────────────────────
if [ "$SEED" = true ]; then
  log "Seeding test data..."
  node "$SCRIPT_DIR/seed-emulator-data.js"
  log "Test data seeded."
fi

if [ "$EMULATORS_ONLY" = true ]; then
  log "Emulators running. Press Ctrl-C to stop."
  log "  Auth emulator:      http://127.0.0.1:$EMU_AUTH_PORT"
  log "  Firestore emulator: http://127.0.0.1:$EMU_FIRESTORE_PORT"
  log "  Emulator UI:        http://127.0.0.1:$EMU_UI_PORT"
  if [ "$_EMU_I_STARTED" = "true" ] && [ -f "$EMU_PID_FILE" ]; then
    wait "$(cat "$EMU_PID_FILE")"
  else
    while emulators_running; do sleep 5; done
  fi
  exit 0
fi

# ── Step 4: Build iOS app ────────────────────────────────────────────────────
if [ -n "$SIM_ID" ]; then
  SIM_DESTINATION="platform=iOS Simulator,id=$SIM_ID"
else
  SIM_DESTINATION="platform=iOS Simulator,name=iPhone 17 Pro"
fi
if [ "$SKIP_BUILD" = false ]; then
  log "Regenerating Xcode project..."
  (cd "$IOS_DIR" && xcodegen generate 2>&1)

  BUILD_START=$(date +%s)
  log "Building for simulator..."
  xcodebuild build \
    -project "$IOS_DIR/Parentodo.xcodeproj" \
    -scheme Parentodo \
    -sdk iphonesimulator \
    -destination "$SIM_DESTINATION" \
    -configuration Debug \
    CODE_SIGN_IDENTITY=- \
    -quiet \
    2>&1

  BUILD_END=$(date +%s)
  log "Build succeeded ($((BUILD_END - BUILD_START))s)"
fi

# ── Step 5: Install and launch with --useEmulators flag ──────────────────────
# Pick the most recently modified .app to avoid stale DerivedData copies
APP_PATH=$(ls -td ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app 2>/dev/null | sed -n 1p)

if [ -z "$APP_PATH" ]; then
  log "ERROR: Could not find Parentodo.app in DerivedData"
  exit 1
fi

log "Booting simulator ${SIM_ID:-iPhone 17 Pro}..."
xcrun simctl boot "${SIM_ID:-iPhone 17 Pro}" 2>/dev/null || true
open_simulator_gui() {
  bash "$SCRIPT_DIR/../build/open-simulator-gui.sh" >/dev/null && return 0
  log "WARN: no DeviceHub.app or Simulator.app; the app is still running headless-safe via simctl"
  return 1
}

open_simulator_gui

log "Installing app..."
xcrun simctl terminate "${SIM_ID:-booted}" com.2pac.parentodo.dev 2>/dev/null || true
xcrun simctl install "${SIM_ID:-booted}" "$APP_PATH"

log "Launching app with --useEmulators..."
xcrun simctl launch "${SIM_ID:-booted}" com.2pac.parentodo.dev --useEmulators

log "App running with Firebase Emulators."
log "  Auth emulator:      http://127.0.0.1:$EMU_AUTH_PORT"
log "  Firestore emulator: http://127.0.0.1:$EMU_FIRESTORE_PORT"
log "  Emulator UI:        http://127.0.0.1:$EMU_UI_PORT"
log "Press Ctrl-C to stop emulators."

# Keep script alive so trap cleanup runs on Ctrl-C
if [ "$_EMU_I_STARTED" = "true" ] && [ -f "$EMU_PID_FILE" ]; then
  wait "$(cat "$EMU_PID_FILE")"
else
  while emulators_running; do sleep 5; done
fi
