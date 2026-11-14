#!/bin/bash
# Drive the Parentodo onboarding journey on a simulator and capture proof.
#
# Usage:
#   ./scripts/verify-onboarding.sh doctor
#   ./scripts/verify-onboarding.sh run [--test <Class>/<method>] [--evidence <dir>] [--keep-emulators]
#
# Exit codes:
#   0  pass (run) or ready (doctor)
#   1  the drive failed
#   2  refused before driving (environment)
#   3  internal error

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(dirname "$SCRIPT_DIR")"
REPO_DIR="$(cd "$SKILL_DIR/../../.." && pwd)"
IOS_DIR="$REPO_DIR/parentodo-ios"
LOG_PREFIX="[verify-onboarding]"
DEFAULT_TEST="LoginOnboardingUITests/testFullOnboarding"
PROJECT_ID="parentodo-4e4c6"
MIN_FREE_GB=8
KEEP_EMULATORS=false
RECORDER_PID=""
UI_LOCK_UDID=""
REFUSALS=0
WARNINGS=0

log() { printf '%s %s\n' "$LOG_PREFIX" "$1"; }
ok() { printf '%s ok      %s\n' "$LOG_PREFIX" "$1"; }
warn() { WARNINGS=$((WARNINGS + 1)); printf '%s warn    %s\n' "$LOG_PREFIX" "$1"; }
refuse() { REFUSALS=$((REFUSALS + 1)); printf '%s REFUSE  %s\n' "$LOG_PREFIX" "$1"; }

if [ ! -d "$IOS_DIR" ]; then
  echo "$LOG_PREFIX ERROR: no parentodo-ios/ under $REPO_DIR" >&2
  exit 3
fi

# shellcheck source=../../../scripts/dev/emulator-lib.sh
source "$REPO_DIR/scripts/dev/emulator-lib.sh"
source "$REPO_DIR/scripts/build/lib/ui-test-lock.sh"
EMU_PORT_OFFSET="${EMU_PORT_OFFSET:-0}"

resolve_simulator() {
  node "$REPO_DIR/scripts/build/ui-test-simulator.js" select "${PARENTODO_SIMULATOR_ID:-}"
}

derived_data_path() {
  "$REPO_DIR/scripts/build/xcodebuild-isolated.sh" --print-derived-data-path
}

dd_holder() {
  local dd="$1" canonical
  canonical="$(cd "$dd" 2>/dev/null && pwd -P || printf '%s' "$dd")"
  ps -ww -axo pid=,command= | awk -v a="$dd" -v b="$canonical" '
    $0 ~ /(^|[[:space:]\/])xcodebuild([[:space:]]|$)/ {
      for (i = 1; i < NF; i++) {
        if ($i == "-derivedDataPath") {
          v = $(i + 1)
          gsub(/"/, "", v)
          if (v == a || v == b) { print $1; exit }
        }
      }
    }'
}

doctor() {
  local tool
  for tool in xcodebuild xcodegen firebase curl python3; do
    if command -v "$tool" >/dev/null 2>&1; then
      ok "tool $tool"
    else
      refuse "missing $tool on PATH"
    fi
  done

  if [ -f "$IOS_DIR/GoogleService-Info-dev.plist" ]; then
    ok "Firebase dev plist source present"
  else
    refuse "missing $IOS_DIR/GoogleService-Info-dev.plist"
  fi

  if [ -f "$IOS_DIR/Parentodo/Resources/GoogleService-Info.plist" ]; then
    ok "app Firebase plist present"
  else
    warn "app Firebase plist absent; run copies it from the dev plist"
  fi

  if [ -f "$IOS_DIR/Parentodo.xcodeproj/project.pbxproj" ]; then
    local plist_refs
    plist_refs=$(grep -c "GoogleService-Info.plist in Resources" \
      "$IOS_DIR/Parentodo.xcodeproj/project.pbxproj" || true)
    if [ "$plist_refs" = "2" ]; then
      ok "project Resources list the Firebase plist"
    else
      warn "project has $plist_refs Resources entries for the plist, want 2; run regenerates the project"
    fi
  else
    warn "Xcode project not generated; run runs xcodegen"
  fi

  if [ -d "$REPO_DIR/functions/node_modules" ] || [ -L "$REPO_DIR/functions/node_modules" ]; then
    ok "functions/node_modules present"
  else
    warn "functions/node_modules absent; the start path links the main checkout copy when one exists"
  fi

  local port holder
  if emulators_running; then
    ok "owned emulator suite up, offset=$EMU_PORT_OFFSET ports=$EMU_AUTH_PORT/$EMU_FIRESTORE_PORT/$EMU_FUNCTIONS_PORT"
    if [ "$EMU_PORT_OFFSET" -ne 0 ]; then
      refuse "suite runs on offset ports; this drive needs the default 9099/8080 suite"
    fi
  else
    local held=false
    for port in 9099 8080 5001; do
      holder=$(lsof -nP -tiTCP:"$port" -sTCP:LISTEN 2>/dev/null | head -1 || true)
      if [ -n "$holder" ]; then
        held=true
        refuse "port $port held by pid $holder, a suite this worktree does not own; stop it first"
      fi
    done
    [ "$held" = false ] && ok "default emulator ports 9099/8080/5001 free"
  fi

  local dd holder_pid
  dd="$(derived_data_path)"
  holder_pid="$(dd_holder "$dd" | head -1)"
  if [ -n "$holder_pid" ]; then
    refuse "a live xcodebuild (pid $holder_pid) already holds $dd"
  else
    ok "derived data free: $dd"
  fi

  local free_gb
  free_gb=$(df -g / | awk 'NR==2 {print $4}')
  if [ "${free_gb:-0}" -ge "$MIN_FREE_GB" ]; then
    ok "free disk ${free_gb} GiB"
  else
    refuse "free disk ${free_gb:-0} GiB, want at least $MIN_FREE_GB"
  fi

  local sim
  if sim="$(resolve_simulator)"; then
    ok "simulator $sim"
  else
    refuse "no simulator; set PARENTODO_SIMULATOR_ID or install an iPhone 17 Pro device"
  fi

  if [ -f "$IOS_DIR/Parentodo.xcodeproj/xcshareddata/xcschemes/ParentodoUITests.xcscheme" ]; then
    ok "ParentodoUITests scheme present"
  else
    warn "ParentodoUITests scheme absent; run regenerates it from project.yml"
  fi

  log "summary refusals=$REFUSALS warnings=$WARNINGS"
  [ "$REFUSALS" -eq 0 ]
}

prepare_app_inputs() {
  local src="$IOS_DIR/GoogleService-Info-dev.plist"
  local dst="$IOS_DIR/Parentodo/Resources/GoogleService-Info.plist"
  if [ ! -f "$dst" ]; then
    if [ ! -f "$src" ]; then
      log "ERROR: missing $src"
      return 1
    fi
    cp "$src" "$dst"
    log "copied the dev Firebase plist into Resources"
  fi
  if ! (cd "$IOS_DIR" && xcodegen generate >/dev/null); then
    log "ERROR: xcodegen generate failed"
    return 1
  fi
  log "regenerated the Xcode project"
}

wipe_stores() {
  local fs="http://127.0.0.1:$EMU_FIRESTORE_PORT/emulator/v1/projects/$PROJECT_ID/databases/(default)/documents"
  local auth="http://127.0.0.1:$EMU_AUTH_PORT/emulator/v1/projects/$PROJECT_ID/accounts"
  if ! curl -fsS -X DELETE "$fs" >/dev/null; then
    log "ERROR: Firestore wipe failed at $fs"
    return 1
  fi
  if ! curl -fsS -X DELETE "$auth" >/dev/null; then
    log "ERROR: Auth wipe failed at $auth"
    return 1
  fi
  log "wiped Firestore and Auth on the owned suite"
}

dump_firestore() {
  local dir="$1/firestore"
  local base="http://127.0.0.1:$EMU_FIRESTORE_PORT/v1/projects/$PROJECT_ID/databases/(default)/documents"
  mkdir -p "$dir"
  curl -fsS -H "Authorization: Bearer owner" "$base/family" > "$dir/family.json" || return 1
  curl -fsS -H "Authorization: Bearer owner" "$base/users" > "$dir/users.json" || return 1

  local family_id
  family_id=$(python3 - "$dir/family.json" <<'PY'
import json
import sys
docs = json.load(open(sys.argv[1])).get("documents", [])
print(docs[0]["name"].split("/")[-1] if docs else "")
PY
)
  if [ -z "$family_id" ]; then
    log "no family document written by the run"
    return 0
  fi
  printf '%s\n' "$family_id" > "$dir/family_id.txt"
  curl -fsS -H "Authorization: Bearer owner" "$base/family/$family_id/members" > "$dir/members.json" || true
  curl -fsS -H "Authorization: Bearer owner" "$base/family/$family_id/todos" > "$dir/todos.json" || true
  log "captured family $family_id with its members and todos"
}

count_docs() {
  python3 - "$1" <<'PY'
import json
import sys
print(len(json.load(open(sys.argv[1])).get("documents", [])))
PY
}

RECORD_SLOT=""
RECORD_ROOT=""
RECORD_PATH=""

start_recording() {
  local simulator="$1"
  local path="$2"
  local dir
  dir=$(dirname "$path")
  RECORD_SLOT="drive-$(basename "$dir")"
  RECORD_ROOT="$dir/record"
  RECORD_PATH="$path"
  PARENTODO_RECORD_ROOT="$RECORD_ROOT" "$REPO_DIR/scripts/dev/record-proof.sh" start \
    --slot "$RECORD_SLOT" --label "onboarding drive" --udid "$simulator" \
    > "$dir/recordVideo.log" 2>&1 || return 1
  return 0
}

stop_recording() {
  [ -n "$RECORD_SLOT" ] || return 0
  local dir
  dir=$(dirname "$RECORD_PATH")
  PARENTODO_RECORD_ROOT="$RECORD_ROOT" "$REPO_DIR/scripts/dev/record-proof.sh" stop \
    --slot "$RECORD_SLOT" >> "$dir/recordVideo.log" 2>&1 || true
  cp "$RECORD_ROOT/$RECORD_SLOT/recording.mov" "$RECORD_PATH" 2>/dev/null || true
  cp "$RECORD_ROOT/$RECORD_SLOT/manifest.txt" "$dir/recording.manifest.txt" 2>/dev/null || true
  RECORD_SLOT=""
}

cleanup_on_exit() {
  local rc=$?
  [ -z "${UI_LOCK_UDID:-}" ] || ui_test_lock_release "$UI_LOCK_UDID"
  stop_recording
  # A simulator left Booted blocks the next build-slot lease.
  if [ -n "${PREPARED_SIMULATOR:-}" ] && pgrep -f "xcodebuild.*$PREPARED_SIMULATOR" >/dev/null 2>&1; then
    log "kept simulator $PREPARED_SIMULATOR booted: another xcodebuild uses it"
  elif [ -n "${PREPARED_SIMULATOR:-}" ]; then
    bash "$REPO_DIR/scripts/build/sim-guard.sh" shutdown "$PREPARED_SIMULATOR" >/dev/null 2>&1 \
      && log "shut down simulator $PREPARED_SIMULATOR" \
      || log "WARN: could not shut down simulator $PREPARED_SIMULATOR"
  fi
  if [ "$KEEP_EMULATORS" = true ]; then
    log "keeping the emulator suite; stop it with ./scripts/local-dev.sh --stop"
  else
    cleanup_emulators || true
  fi
  return "$rc"
}

run_verification() {
  local test_id="$1"
  local evidence_dir="$2"

  doctor || true
  if [ "$REFUSALS" -gt 0 ]; then
    log "REFUSED: fix the refusals above, then re-run"
    exit 2
  fi

  local simulator dd
  if ! simulator="$(resolve_simulator)"; then
    log "ERROR: no simulator"
    exit 3
  fi
  dd="$(derived_data_path)"

  mkdir -p "$evidence_dir"
  prepare_app_inputs || exit 3

  trap cleanup_on_exit EXIT
  if ! start_or_reuse_emulators "$REPO_DIR"; then
    log "ERROR: the emulator suite did not start"
    exit 3
  fi
  log "suite auth=$EMU_AUTH_PORT firestore=$EMU_FIRESTORE_PORT functions=$EMU_FUNCTIONS_PORT offset=$EMU_PORT_OFFSET"

  if [ "$EMU_PORT_OFFSET" -ne 0 ]; then
    log "REFUSED: the suite started on offset ports; the UI runner needs 9099/8080"
    exit 2
  fi

  wipe_stores || exit 3

  # Set before prepare: a failure inside prepare can still leave the device Booted.
  PREPARED_SIMULATOR="$simulator"
  bash "$REPO_DIR/scripts/build/sim-guard.sh" prepare "$simulator" || exit 3
  if xcrun simctl keychain "$simulator" reset >/dev/null 2>&1; then
    log "reset the simulator keychain"
  else
    log "WARN: keychain reset failed; --resetAuth still clears a stale session"
  fi

  local video="$evidence_dir/onboarding.mp4"
  if start_recording "$simulator" "$video"; then
    log "recording the simulator screen to $video"
  else
    log "WARN: simulator recording did not start; see $evidence_dir/recordVideo.log"
    stop_recording
  fi

  local xcresult="$evidence_dir/run.xcresult"
  rm -rf "$xcresult"

  log "driving ParentodoUITests/$test_id"
  ui_test_lock_acquire "$simulator" "verify-onboarding" || exit 3
  UI_LOCK_UDID="$simulator"
  node "$REPO_DIR/scripts/build/ui-test-simulator.js" prepare "$simulator" || exit 3
  local test_rc=0
  (cd "$IOS_DIR" && xcodebuild test \
    -project Parentodo.xcodeproj \
    -scheme ParentodoUITests \
    -destination "platform=iOS Simulator,id=$simulator" \
    -derivedDataPath "$dd" \
    -enableCodeCoverage NO \
    -resultBundlePath "$xcresult" \
    -only-testing:"ParentodoUITests/$test_id" \
    -parallel-testing-enabled NO \
    -maximum-concurrent-test-simulator-destinations 1 \
    CODE_SIGN_IDENTITY=- \
    "PARENTODO_EMULATOR_PORT_OFFSET=$EMU_PORT_OFFSET") 2>&1 \
    | tee "$evidence_dir/xcodebuild.log"
  test_rc=${PIPESTATUS[0]}
  ui_test_lock_release "$UI_LOCK_UDID"
  UI_LOCK_UDID=""
  stop_recording
  log "xcodebuild rc=$test_rc"

  local video_bytes=0
  if [ -f "$video" ]; then
    video_bytes=$(wc -c < "$video" | tr -d ' ')
  fi
  log "recording bytes=$video_bytes"
  [ "$video_bytes" -ge 102400 ] || log "WARN: recording missing or under 100 KiB"

  local total="" failed="" attachments=0
  if [ -d "$xcresult" ]; then
    if xcrun xcresulttool get test-results summary --path "$xcresult" --compact \
      > "$evidence_dir/test-summary.json" 2>/dev/null; then
      total=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("totalTestCount",""))' \
        "$evidence_dir/test-summary.json" 2>/dev/null || true)
      failed=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("failedTests",""))' \
        "$evidence_dir/test-summary.json" 2>/dev/null || true)
    fi
    mkdir -p "$evidence_dir/attachments"
    if xcrun xcresulttool export attachments --path "$xcresult" \
      --output-path "$evidence_dir/attachments" >/dev/null 2>&1; then
      attachments=$(find "$evidence_dir/attachments" -type f ! -name 'manifest.json' | wc -l | tr -d ' ')
    fi
  fi

  dump_firestore "$evidence_dir" || log "WARN: the Firestore dump failed"

  local families="?"
  if [ -f "$evidence_dir/firestore/family.json" ]; then
    families=$(count_docs "$evidence_dir/firestore/family.json" 2>/dev/null || printf '?')
  fi

  [ "$attachments" -gt 0 ] || log "WARN: no attachments exported from the xcresult"

  local verdict="fail"
  if [ "$test_rc" -eq 0 ] && [ "${failed:-1}" = "0" ] \
    && [ -n "$total" ] && [ "$total" -ge 1 ] && [ "$families" != "?" ] && [ "$families" -ge 1 ] \
    && [ "$video_bytes" -ge 102400 ]; then
    verdict="pass"
  fi

  {
    printf 'verdict=%s\n' "$verdict"
    printf 'test=ParentodoUITests/%s\n' "$test_id"
    printf 'test_rc=%s total_tests=%s failed_tests=%s attachments=%s families=%s\n' \
      "$test_rc" "${total:-?}" "${failed:-?}" "$attachments" "$families"
    printf 'video=%s bytes=%s\n' "$video" "$video_bytes"
    printf 'simulator=%s\n' "$simulator"
    printf 'derived_data=%s\n' "$dd"
    printf 'suite=auth:%s firestore:%s functions:%s offset:%s\n' \
      "$EMU_AUTH_PORT" "$EMU_FIRESTORE_PORT" "$EMU_FUNCTIONS_PORT" "$EMU_PORT_OFFSET"
    printf 'commit=%s\n' "$(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || printf 'unknown')"
    printf 'evidence=%s\n' "$evidence_dir"
    printf 'ran_at=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  } > "$evidence_dir/summary.txt"

  log "evidence=$evidence_dir"
  cat "$evidence_dir/summary.txt"
  log "artifacts: $evidence_dir"
  log "video: $video ($video_bytes bytes)"
  [ "$verdict" = "pass" ]
}

COMMAND="${1:-}"
case "$COMMAND" in
  doctor)
    shift
    doctor
    rc=$?
    exit "$rc"
    ;;
  run)
    shift
    TEST_ID="$DEFAULT_TEST"
    EVIDENCE_DIR="/tmp/parentodo-onboarding-verify/$(date -u '+%Y%m%dT%H%M%SZ')"
    while [ $# -gt 0 ]; do
      case "$1" in
        --test) TEST_ID="${2:-}"; shift 2 ;;
        --evidence) EVIDENCE_DIR="${2:-}"; shift 2 ;;
        --keep-emulators) KEEP_EMULATORS=true; shift ;;
        *)
          echo "$LOG_PREFIX ERROR: unknown option '$1'" >&2
          exit 3
          ;;
      esac
    done
    if [ -z "$TEST_ID" ] || [ -z "$EVIDENCE_DIR" ]; then
      echo "$LOG_PREFIX ERROR: --test and --evidence need a value" >&2
      exit 3
    fi
    run_verification "$TEST_ID" "$EVIDENCE_DIR"
    rc=$?
    exit "$rc"
    ;;
  *)
    sed -n '2,12p' "${BASH_SOURCE[0]}"
    exit 3
    ;;
esac
