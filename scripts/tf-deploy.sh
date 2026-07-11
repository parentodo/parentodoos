#!/bin/bash
# Manual dev TestFlight deployment.
# Verifies the app and backend, deploys Firebase dependencies, then uploads the app.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
IOS_DIR="$REPO_DIR/parentodo-ios"
PROJECT_ID="parentodo-4e4c6"
EXPECTED_BRANCH="dev/build"
LOG_PREFIX="[tf-deploy]"

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }
fail() { echo "$LOG_PREFIX ERROR: $1" >&2; exit 1; }

cd "$REPO_DIR"
CURRENT_BRANCH=$(git branch --show-current)
[ "$CURRENT_BRANCH" = "$EXPECTED_BRANCH" ] \
  || fail "Run from $EXPECTED_BRANCH (current: ${CURRENT_BRANCH:-detached})."
[ -z "$(git status --porcelain)" ] \
  || fail "Working tree must be clean before deployment."

log "Running the complete iOS build and emulator-backed test suite..."
"$SCRIPT_DIR/local-build.sh"

log "Running Cloud Functions lint and unit tests..."
(
  cd "$REPO_DIR/functions"
  npm run lint
  npm test
)

log "Running Cloud Functions emulator integration tests..."
firebase emulators:exec \
  --config "$REPO_DIR/firebase.rules-test.json" \
  --only auth,firestore,functions \
  --project "$PROJECT_ID" \
  "FUNCTIONS_EMULATOR_HOST=127.0.0.1:5001 npm --prefix functions run test:emulator"

log "Deploying Cloud Functions..."
firebase deploy --only functions --project "$PROJECT_ID"

log "Deploying parentodo-dev Firestore Rules..."
firebase deploy --only firestore:parentodo-dev --project "$PROJECT_ID"

log "Building and uploading the dev app to TestFlight..."
(
  cd "$IOS_DIR"
  LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 bundle exec fastlane dev skip_tests:true
)

log "Dev backend and app deployment completed."
