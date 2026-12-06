#!/bin/bash
# Manual dev Firebase and TestFlight deployment.
# Builds and uploads the app after local-build verification has completed separately.
#
#   tf-deploy.sh                  dev Functions, parentodo-dev Rules, then the dev TestFlight app
#   tf-deploy.sh --app-only       only the dev TestFlight app (a TestFlight-only order)
#   tf-deploy.sh --backend-only   only dev Functions and parentodo-dev Rules
#   tf-deploy.sh --dry-run        check branch, tree and release gate, print the plan, deploy nothing
#
# Production (the release lane, parentodo-prod, hosting, deletions) is never deployed from here.

set -euo pipefail

RUN_BACKEND=true
RUN_APP=true
DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --app-only) RUN_BACKEND=false ;;
    --backend-only) RUN_APP=false ;;
    --dry-run) DRY_RUN=true ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "[tf-deploy] ERROR: unknown option '$arg'. Fix: use --app-only, --backend-only or --dry-run (see --help)." >&2; exit 2 ;;
  esac
done
if [ "$RUN_BACKEND" = false ] && [ "$RUN_APP" = false ]; then
  echo "[tf-deploy] ERROR: --app-only and --backend-only together deploy nothing. Fix: pass one of them, or neither for both." >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
DERIVED_DATA_CLEANUP_HOURS="${DERIVED_DATA_CLEANUP_HOURS:-6}"
IOS_DIR="$REPO_DIR/parentodo-ios"
PROJECT_ID="parentodo-4e4c6"
EXPECTED_BRANCH="dev/build"
LOG_PREFIX="[tf-deploy]"

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }
fail() { echo "$LOG_PREFIX ERROR: $1" >&2; exit 1; }
if [ "$DRY_RUN" = true ]; then
  firebase() { log "dry-run: would run firebase $*"; }
  bundle() { log "dry-run: would run bundle $*"; }
fi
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

LATEST_EVIDENCE_FILE="${LATEST_EVIDENCE_FILE:-/tmp/parentodo-release-latest}"
EXPECTED_RELEASE_SHA="${EXPECTED_RELEASE_SHA:-$(git rev-parse HEAD)}"

release_gate_sha() {
  [ -f "${1:-}/release-gate.json" ] || return 1
  sed -n 's/.*"expected_release_sha":"\([0-9a-f]\{40\}\)".*/\1/p' "${1}/release-gate.json"
}

if [ -z "${RELEASE_EVIDENCE_DIR:-}" ] && [ -f "$LATEST_EVIDENCE_FILE" ]; then
  RELEASE_EVIDENCE_DIR="$(cat "$LATEST_EVIDENCE_FILE")"
fi

# A harness-only delta since the verified commit does not change the app or the
# functions bytes, so the receipts stay valid: reuse them instead of re-running
# release-verify (whose local_build gate reruns the 4,500-test harness suite).
harness_only_delta() {
  local from="$1" to="$2" outside
  [ -n "$from" ] || return 1
  git cat-file -e "$from^{commit}" 2>/dev/null || return 1
  git cat-file -e "$to^{commit}" 2>/dev/null || return 1
  outside="$(git -C "$REPO_DIR" diff --name-only "$from..$to" -- \
      ':(exclude)scripts/**' ':(exclude).agents/**' ':(exclude).claude/**' \
      ':(exclude)parentodo-ios/fastlane/**' ':(exclude)parentodo-ios/ParentodoTests/**' ':(exclude)parentodo-ios/ParentodoUITests/**' \
      ':(exclude)docs/**' ':(exclude)*/AGENTS.md' ':(exclude)*/CLAUDE.md')" || return 1
  [ -z "$outside" ]
}

GATE_SHA="$(release_gate_sha "${RELEASE_EVIDENCE_DIR:-}" || true)"
if [ "$GATE_SHA" = "$EXPECTED_RELEASE_SHA" ]; then
  log "Reusing the release receipts at $RELEASE_EVIDENCE_DIR"
elif [ "$(git rev-parse "$GATE_SHA^{commit}" 2>/dev/null)" = "$EXPECTED_RELEASE_SHA" ]; then
  log "Reusing the release receipts at $RELEASE_EVIDENCE_DIR"
elif harness_only_delta "$GATE_SHA" "$EXPECTED_RELEASE_SHA"; then
  log "Reusing the release receipts at $RELEASE_EVIDENCE_DIR: the delta from $GATE_SHA to $EXPECTED_RELEASE_SHA is harness and docs only, so the app and functions bytes are unchanged."
else
  if [ "$DRY_RUN" = true ]; then
    log "dry-run: no release receipts for $EXPECTED_RELEASE_SHA; a real run starts release-verify.sh first. Nothing was deployed."
    exit 0
  fi
  log "No release receipts for $EXPECTED_RELEASE_SHA; creating them first."
  "$SCRIPT_DIR/release-verify.sh"
  RELEASE_EVIDENCE_DIR="$(cat "$LATEST_EVIDENCE_FILE")"
fi
export RELEASE_EVIDENCE_DIR EXPECTED_RELEASE_SHA

validate_release_gate
log "Using the separately verified dev/build commit: $(git rev-parse HEAD)"

log "Plan: backend=$RUN_BACKEND app=$RUN_APP dry_run=$DRY_RUN"

if [ "$RUN_BACKEND" = true ]; then
validate_release_gate
log "Deploying Cloud Functions..."
firebase deploy --only functions --project "$PROJECT_ID" --non-interactive

validate_release_gate
log "Deploying parentodo-dev Firestore Rules..."
firebase deploy --only firestore:parentodo-dev --project "$PROJECT_ID" --non-interactive
fi

if [ "$RUN_APP" = true ]; then
validate_release_gate
log "Building and uploading the dev app to TestFlight..."
(
  cd "$IOS_DIR"
  # Bundler writes the running platform into the lockfile, and the dev lane refuses a dirty tree.
  BUNDLE_DIR="$(mktemp -d)"
  completed=false; trap 'exit_status=$?; rm -rf "$BUNDLE_DIR"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
  cp Gemfile Gemfile.lock "$BUNDLE_DIR/"
  BUNDLE_GEMFILE="$BUNDLE_DIR/Gemfile" LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 bundle exec fastlane dev skip_tests:true
  completed=true
)
fi

if [ "$DRY_RUN" = true ]; then
  log "dry-run: the release gate is valid for $EXPECTED_RELEASE_SHA. Nothing was deployed."
  exit 0
fi

log "Pruning inactive worktree DerivedData older than ${DERIVED_DATA_CLEANUP_HOURS}h..."
"$SCRIPT_DIR/../build/clean-derived-data.sh" --worktrees "$DERIVED_DATA_CLEANUP_HOURS" --force

log "Dev backend and app deployment completed."
