#!/bin/bash
# Entry point that creates the six release receipts for HEAD and seals the gate.
# tf-deploy.sh calls it when the gate for the current commit is missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/../build/build-paths.sh"
SIMULATOR_ID="${PARENTODO_SIMULATOR_ID:-}"
LATEST_FILE="${LATEST_EVIDENCE_FILE:-/tmp/parentodo-release-latest}"
LOG_PREFIX="[release-verify]"

log() { echo "$LOG_PREFIX $(date '+%H:%M:%S') $1"; }
fail() { echo "$LOG_PREFIX ERROR: $1" >&2; exit 1; }

cd "$REPO_DIR"

[ "$(git branch --show-current)" = "dev/build" ] \
  || fail "Run from dev/build (current: $(git branch --show-current))."
[ -z "$(git status --porcelain)" ] \
  || fail "Working tree must be clean before creating release receipts."

EXPECTED_RELEASE_SHA="$(git rev-parse HEAD)"
export EXPECTED_RELEASE_SHA

RELEASE_EVIDENCE_DIR="${RELEASE_EVIDENCE_DIR:-/tmp/parentodo-release-$(date +%s)}"
mkdir -p "$RELEASE_EVIDENCE_DIR"
chmod 700 "$RELEASE_EVIDENCE_DIR"
RELEASE_EVIDENCE_DIR="$(cd "$RELEASE_EVIDENCE_DIR" && pwd -P)"
export RELEASE_EVIDENCE_DIR

log "sha=$EXPECTED_RELEASE_SHA evidence=$RELEASE_EVIDENCE_DIR"

if [ -z "$SIMULATOR_ID" ]; then
  fail "PARENTODO_SIMULATOR_ID is required for the release gate; refusing to borrow whichever simulator happens to be idle."
fi
export PARENTODO_SIMULATOR_ID="$SIMULATOR_ID"
log "simulator=$SIMULATOR_ID"

# local_build starts and stops the emulator suite itself, on its own build-slot port
# offset. A default-offset suite started here is refused by emulator-lib ("Refusing to
# stop the running emulator suite: it uses port offset 0, but this run needs offset 10"),
# so this script leaves the emulator lifecycle to the gate that needs it.
run_gate() {
  local gate="$1"; shift
  log "gate=$gate start"
  ruby scripts/release/run-release-verification.rb --gate "$gate" -- "$@"
  log "gate=$gate ok"
}

( cd parentodo-ios && xcodegen generate >/dev/null 2>&1 ) || fail "xcodegen generate failed"
run_gate strict_lint /bin/sh -c 'cd parentodo-ios && swiftlint lint --strict --quiet Parentodo/Sources'
run_gate architecture /bin/sh -c 'if [ ! -f parentodo-ios/ArchitectureRules/.build/release/architecture-check ]; then swift build -c release --package-path parentodo-ios/ArchitectureRules >/dev/null 2>&1; fi; parentodo-ios/ArchitectureRules/.build/release/architecture-check parentodo-ios/Parentodo/Sources'
run_gate local_build /bin/sh -c './scripts/local-build.sh && scripts/verify/run-functions-emulator-suite.sh --port-offset 450'
APP_BUILD_DD="$(derived_data_root)/release-gate-dd-$EXPECTED_RELEASE_SHA"
run_gate app_build xcodebuild build -project parentodo-ios/Parentodo.xcodeproj -scheme Parentodo -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$APP_BUILD_DD" CODE_SIGNING_ALLOWED=NO
MERGE_GATE=true node scripts/verify/privacy-code-scan.js --built "$APP_BUILD_DD/Build/Products/Debug-iphoneos/Parentodo.app" \
  || fail "the device build failed the privacy check, so the release gate is not sealed. Fix: remove each hit it printed."

log "sealing the release gate"
/usr/bin/ruby -I parentodo-ios/fastlane -r family_create_release_checkpoint \
  -e 'FamilyCreateReleaseCheckpoint.prepare_gate!(repo_root: Dir.pwd, env: ENV)'

printf '%s\n' "$RELEASE_EVIDENCE_DIR" > "$LATEST_FILE"
log "release gate ready: $RELEASE_EVIDENCE_DIR"
