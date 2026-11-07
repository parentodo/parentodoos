#!/bin/bash
# Manual dev Firebase and TestFlight deployment.
# Builds and uploads the app after local-build verification has completed separately.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
DERIVED_DATA_CLEANUP_HOURS="${DERIVED_DATA_CLEANUP_HOURS:-6}"
IOS_DIR="$REPO_DIR/parentodo-ios"
PROJECT_ID="parentodo-4e4c6"
EXPECTED_BRANCH="dev/build"
LOG_PREFIX="[tf-deploy]"

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }
fail() { echo "$LOG_PREFIX ERROR: $1" >&2; exit 1; }
validate_release_gate() {
  /usr/bin/ruby -I "$IOS_DIR/fastlane" -r family_create_release_checkpoint \
    -e 'FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: Dir.pwd, env: ENV)'
}

cd "$REPO_DIR"
CURRENT_BRANCH=$(git branch --show-current)
[ "$CURRENT_BRANCH" = "$EXPECTED_BRANCH" ] \
  || fail "Run from $EXPECTED_BRANCH (current: ${CURRENT_BRANCH:-detached})."
[ -z "$(git status --porcelain)" ] \
  || fail "Working tree must be clean before deployment."

LATEST_EVIDENCE_FILE="/tmp/parentodo-release-latest"
if [ -z "${RELEASE_EVIDENCE_DIR:-}" ] || [ ! -f "${RELEASE_EVIDENCE_DIR}/release-gate.json" ]; then
  log "No release receipts for this commit; creating them first."
  "$SCRIPT_DIR/release-verify.sh"
  RELEASE_EVIDENCE_DIR="$(cat "$LATEST_EVIDENCE_FILE")"
fi
export RELEASE_EVIDENCE_DIR
export EXPECTED_RELEASE_SHA="${EXPECTED_RELEASE_SHA:-$(git rev-parse HEAD)}"

validate_release_gate
log "Using the separately verified dev/build commit: $(git rev-parse HEAD)"

validate_release_gate
log "Deploying Cloud Functions..."
firebase deploy --only functions --project "$PROJECT_ID" --non-interactive

validate_release_gate
log "Deploying parentodo-dev Firestore Rules..."
firebase deploy --only firestore:parentodo-dev --project "$PROJECT_ID" --non-interactive

validate_release_gate
log "Building and uploading the dev app to TestFlight..."
(
  cd "$IOS_DIR"
  LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 bundle exec fastlane dev skip_tests:true
)

log "Pruning inactive worktree DerivedData older than ${DERIVED_DATA_CLEANUP_HOURS}h..."
"$SCRIPT_DIR/clean-derived-data.sh" --worktrees "$DERIVED_DATA_CLEANUP_HOURS" --force

log "Dev backend and app deployment completed."
