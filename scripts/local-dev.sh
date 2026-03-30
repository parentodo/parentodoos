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
REPO_DIR="$(dirname "$SCRIPT_DIR")"
IOS_DIR="$REPO_DIR/parentodo-ios"
PID_FILE="/tmp/parentodo-emulators.pid"
LOG_PREFIX="[local-dev]"
SEED=false
SKIP_BUILD=false
EMULATORS_ONLY=false

# ── Parse arguments ──────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stop)
      if [ -f "$PID_FILE" ]; then
        kill "$(cat "$PID_FILE")" 2>/dev/null || true
        rm -f "$PID_FILE"
        echo "$LOG_PREFIX Emulators stopped."
      else
        echo "$LOG_PREFIX No running emulators found."
      fi
      exit 0
      ;;
    --seed) SEED=true; shift ;;
    --skip-build) SKIP_BUILD=true; shift ;;
    --emulators-only) EMULATORS_ONLY=true; shift ;;
    *) echo "$LOG_PREFIX Unknown option '$1'" >&2; exit 1 ;;
  esac
done

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }

# ── Cleanup function ─────────────────────────────────────────────────────────
cleanup() {
  log "Shutting down emulators..."
  if [ -f "$PID_FILE" ]; then
    kill "$(cat "$PID_FILE")" 2>/dev/null || true
    rm -f "$PID_FILE"
  fi
}
trap cleanup EXIT SIGINT SIGTERM

# ── Step 1: Kill any existing emulators ──────────────────────────────────────
if [ -f "$PID_FILE" ]; then
  log "Stopping previous emulators..."
  kill "$(cat "$PID_FILE")" 2>/dev/null || true
  rm -f "$PID_FILE"
  sleep 1
fi

# ── Step 2: Start Firebase emulators in background ───────────────────────────
log "Starting Firebase emulators..."
cd "$REPO_DIR"
firebase emulators:start --only auth,firestore --project parentodo-4e4c6 &
EMU_PID=$!
echo "$EMU_PID" > "$PID_FILE"

# Wait for BOTH emulators to be ready (hub comes up before auth is registered)
log "Waiting for emulators to be ready..."
for i in $(seq 1 60); do
  HUB=$(curl -s http://127.0.0.1:4400/emulators 2>/dev/null || true)
  if echo "$HUB" | grep -q '"auth"' 2>/dev/null && echo "$HUB" | grep -q '"firestore"' 2>/dev/null; then
    log "Emulators ready (auth + firestore)."
    break
  fi
  if [ "$i" -eq 60 ]; then
    log "ERROR: Emulators did not start within 60 seconds."
    exit 1
  fi
  sleep 1
done

# ── Step 3: Seed test data (optional) ────────────────────────────────────────
if [ "$SEED" = true ]; then
  log "Seeding test data..."
  node "$SCRIPT_DIR/seed-emulator-data.js"
  log "Test data seeded."
fi

if [ "$EMULATORS_ONLY" = true ]; then
  log "Emulators running. Press Ctrl-C to stop."
  log "  Auth emulator:      http://127.0.0.1:9099"
  log "  Firestore emulator: http://127.0.0.1:8080"
  log "  Emulator UI:        http://127.0.0.1:4000"
  wait "$EMU_PID"
  exit 0
fi

# ── Step 4: Build iOS app ────────────────────────────────────────────────────
if [ "$SKIP_BUILD" = false ]; then
  log "Regenerating Xcode project..."
  (cd "$IOS_DIR" && xcodegen generate 2>&1)

  BUILD_START=$(date +%s)
  log "Building for simulator..."
  xcodebuild build \
    -project "$IOS_DIR/Parentodo.xcodeproj" \
    -scheme Parentodo \
    -sdk iphonesimulator \
    -destination "platform=iOS Simulator,name=iPhone 17 Pro" \
    -configuration Debug \
    CODE_SIGN_IDENTITY=- \
    -quiet \
    2>&1

  BUILD_END=$(date +%s)
  log "Build succeeded ($((BUILD_END - BUILD_START))s)"
fi

# ── Step 5: Install and launch with --useEmulators flag ──────────────────────
# Pick the most recently modified .app to avoid stale DerivedData copies
APP_PATH=$(ls -td ~/Library/Developer/Xcode/DerivedData/Parentodo-*/Build/Products/Debug-iphonesimulator/Parentodo.app 2>/dev/null | head -1)

if [ -z "$APP_PATH" ]; then
  log "ERROR: Could not find Parentodo.app in DerivedData"
  exit 1
fi

log "Booting iPhone 17 Pro simulator..."
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null || true
open -a Simulator

log "Installing app..."
xcrun simctl terminate booted com.2pac.parentodo.dev 2>/dev/null || true
xcrun simctl install booted "$APP_PATH"

log "Launching app with --useEmulators..."
xcrun simctl launch booted com.2pac.parentodo.dev --useEmulators

log "App running with Firebase Emulators."
log "  Auth emulator:      http://127.0.0.1:9099"
log "  Firestore emulator: http://127.0.0.1:8080"
log "  Emulator UI:        http://127.0.0.1:4000"
log "Press Ctrl-C to stop emulators."

# Keep script alive so trap cleanup runs on Ctrl-C
wait "$EMU_PID"
