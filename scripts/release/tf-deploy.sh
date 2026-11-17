#!/bin/bash
# Manual dev Firebase and TestFlight deployment.
# Builds and uploads the app after local-build verification has completed separately.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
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

GEMFILE_LOCK="$IOS_DIR/Gemfile.lock"
GEMFILE_LOCK_SNAPSHOT="$(mktemp)"
cp "$GEMFILE_LOCK" "$GEMFILE_LOCK_SNAPSHOT"
restore_gemfile_lock() {
  if ! cmp -s "$GEMFILE_LOCK_SNAPSHOT" "$GEMFILE_LOCK"; then
    cp "$GEMFILE_LOCK_SNAPSHOT" "$GEMFILE_LOCK"
    log "Restored Gemfile.lock after bundler rewrote it; commit a real lockfile change on its own."
  fi
  rm -f "$GEMFILE_LOCK_SNAPSHOT"
}
trap restore_gemfile_lock EXIT

LATEST_EVIDENCE_FILE="${LATEST_EVIDENCE_FILE:-/tmp/parentodo-release-latest}"
EXPECTED_RELEASE_SHA="${EXPECTED_RELEASE_SHA:-$(git rev-parse HEAD)}"

release_gate_sha() {
  [ -f "${1:-}/release-gate.json" ] || return 1
  sed -n 's/.*"expected_release_sha":"\([0-9a-f]\{40\}\)".*/\1/p' "${1}/release-gate.json"
}

if [ -z "${RELEASE_EVIDENCE_DIR:-}" ] && [ -f "$LATEST_EVIDENCE_FILE" ]; then
  RELEASE_EVIDENCE_DIR="$(cat "$LATEST_EVIDENCE_FILE")"
fi

if [ "$(release_gate_sha "${RELEASE_EVIDENCE_DIR:-}" || true)" = "$EXPECTED_RELEASE_SHA" ]; then
  log "Reusing the release receipts at $RELEASE_EVIDENCE_DIR"
else
  log "No release receipts for $EXPECTED_RELEASE_SHA; creating them first."
  "$SCRIPT_DIR/release-verify.sh"
  RELEASE_EVIDENCE_DIR="$(cat "$LATEST_EVIDENCE_FILE")"
fi
export RELEASE_EVIDENCE_DIR EXPECTED_RELEASE_SHA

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
"$SCRIPT_DIR/../build/clean-derived-data.sh" --worktrees "$DERIVED_DATA_CLEANUP_HOURS" --force

log "Dev backend and app deployment completed."
