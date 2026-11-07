#!/bin/bash
# Entry point that creates the six release receipts for HEAD and seals the gate.
# tf-deploy.sh calls it when the gate for the current commit is missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
SIMULATOR_ID="${PARENTODO_SIMULATOR_ID:-}"
LATEST_FILE="/tmp/parentodo-release-latest"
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
  SIMULATOR_ID="$(xcrun simctl list devices available -j \
    | /usr/bin/python3 -c 'import json,sys
d=json.load(sys.stdin)["devices"]
for runtime in d.values():
    for device in runtime:
        if device.get("isAvailable"):
            print(device["udid"]); raise SystemExit' )"
fi
[ -n "$SIMULATOR_ID" ] || fail "No available simulator; set PARENTODO_SIMULATOR_ID."
export PARENTODO_SIMULATOR_ID="$SIMULATOR_ID"
log "simulator=$SIMULATOR_ID"

EMULATORS_STARTED=0
if ! lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1; then
  log "starting the emulator suite"
  ./scripts/local-dev.sh --emulators-only > "$RELEASE_EVIDENCE_DIR/emulators.log" 2>&1 &
  EMULATORS_STARTED=1
  for _ in $(seq 1 90); do
    if lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1 \
      && lsof -nP -iTCP:9099 -sTCP:LISTEN >/dev/null 2>&1; then break; fi
    sleep 2
  done
  lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1 || fail "emulators did not come up"
fi

cleanup() {
  if [ "$EMULATORS_STARTED" = "1" ]; then
    log "stopping the emulator suite this run started"
    ./scripts/local-dev.sh --stop >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

run_gate() {
  local gate="$1"; shift
  log "gate=$gate start"
  ruby scripts/run-release-verification.rb --gate "$gate" -- "$@"
  log "gate=$gate ok"
}

( cd parentodo-ios && xcodegen generate >/dev/null 2>&1 ) || fail "xcodegen generate failed"
run_gate strict_lint /bin/sh -c 'cd parentodo-ios && swiftlint lint --strict --quiet Parentodo/Sources'
run_gate architecture /bin/sh -c 'if [ ! -f parentodo-ios/ArchitectureRules/.build/release/architecture-check ]; then swift build -c release --package-path parentodo-ios/ArchitectureRules >/dev/null 2>&1; fi; parentodo-ios/ArchitectureRules/.build/release/architecture-check parentodo-ios/Parentodo/Sources'
run_gate test_only xcodebuild test -project parentodo-ios/Parentodo.xcodeproj -scheme Parentodo -configuration Debug -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -derivedDataPath /tmp/release-gate-dd -only-testing:ParentodoTests -parallel-testing-enabled NO
run_gate debug_build xcodebuild build -project parentodo-ios/Parentodo.xcodeproj -scheme Parentodo -configuration Debug -destination "platform=iOS Simulator,id=$SIMULATOR_ID" -derivedDataPath /tmp/release-gate-dd
run_gate release_build xcodebuild build -project parentodo-ios/Parentodo.xcodeproj -scheme Parentodo -configuration Release -destination "generic/platform=iOS Simulator" -derivedDataPath /tmp/release-gate-dd
run_gate local_build /bin/sh -c './scripts/local-build.sh'

log "sealing the release gate"
/usr/bin/ruby -I parentodo-ios/fastlane -r family_create_release_checkpoint \
  -e 'FamilyCreateReleaseCheckpoint.prepare_gate!(repo_root: Dir.pwd, env: ENV)'

printf '%s\n' "$RELEASE_EVIDENCE_DIR" > "$LATEST_FILE"
log "release gate ready: $RELEASE_EVIDENCE_DIR"
