#!/bin/bash
# Prove the Parentodo Todo lifecycle on a simulator: complete a Guide Todo through the
# UI and assert the server recorded it as done. The one UI test that drives it,
# UserFlowUITests, does not tap Undo (the undo suite was deleted in 464e54c0).
#
# Usage:
#   ./scripts/verify-todo-lifecycle.sh doctor
#   ./scripts/verify-todo-lifecycle.sh run [--evidence <dir>] [--keep-emulators]
#   ./scripts/verify-todo-lifecycle.sh check <evidence dir>
#
# Exit codes:
#   0  pass (run) or ready (doctor)
#   1  the drive or the document check failed
#   2  refused before driving (environment)
#   3  internal error

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(dirname "$SCRIPT_DIR")"
REPO_DIR="$(cd "$SKILL_DIR/../../.." && pwd)"
LAUNCHER="$REPO_DIR/.agents/skills/verify-onboarding/scripts/verify-onboarding.sh"
LOG_PREFIX="[verify-todo-lifecycle]"
TEST_ID="UserFlowUITests/testSignupOnboardingGuideThenTodoLifecycle"

log() { printf '%s %s\n' "$LOG_PREFIX" "$1"; }

check_documents() {
  local evidence_dir="$1"
  python3 - "$evidence_dir" <<'PY'
import json
import os
import sys

evidence = sys.argv[1]
path = os.path.join(evidence, "firestore", "todos.json")
if not os.path.exists(path):
    print("FAIL no firestore/todos.json in the evidence; the dump did not run")
    raise SystemExit(1)

documents = json.load(open(path)).get("documents", [])
if not documents:
    print("FAIL no Todo document survived the run")
    raise SystemExit(1)

statuses = []
for document in documents:
    fields = document.get("fields", {})
    statuses.append(fields.get("status", {}).get("stringValue", "?"))

done = [s for s in statuses if s == "done"]
print("todos=%d statuses=%s" % (len(documents), ",".join(statuses)))
if not done:
    print("FAIL no Todo document is done; the completion never reached the server")
    raise SystemExit(1)
print("PASS %d Todo document(s) recorded as done on the server" % len(done))
PY
}

run() {
  local evidence_dir="$1"
  shift
  "$LAUNCHER" run --test "$TEST_ID" --evidence "$evidence_dir" "$@"
  local drive_rc=$?

  local check_rc=0
  if [ "$drive_rc" -eq 0 ]; then
    log "re-checking the documents the drive left behind"
    check_documents "$evidence_dir"
    check_rc=$?
  else
    log "drive exited $drive_rc; skipping the document check"
    check_rc=$drive_rc
  fi

  local verdict="fail"
  if [ "$drive_rc" -eq 0 ] && [ "$check_rc" -eq 0 ]; then
    verdict="pass"
  fi
  {
    printf 'verdict=%s\n' "$verdict"
    printf 'test=ParentodoUITests/%s\n' "$TEST_ID"
    printf 'drive_rc=%s document_check_rc=%s\n' "$drive_rc" "$check_rc"
    printf 'evidence=%s\n' "$evidence_dir"
    printf 'ran_at=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  } > "$evidence_dir/todo-lifecycle-summary.txt"
  cat "$evidence_dir/todo-lifecycle-summary.txt"

  [ "$verdict" = "pass" ]
}

COMMAND="${1:-}"
case "$COMMAND" in
  doctor)
    shift
    "$LAUNCHER" doctor
    exit $?
    ;;
  check)
    shift
    EVIDENCE_DIR="${1:-}"
    if [ -z "$EVIDENCE_DIR" ] || [ ! -d "$EVIDENCE_DIR" ]; then
      echo "$LOG_PREFIX ERROR: check needs an existing evidence directory" >&2
      exit 3
    fi
    check_documents "$EVIDENCE_DIR"
    exit $?
    ;;
  run)
    shift
    EVIDENCE_DIR="/tmp/parentodo-todo-lifecycle-verify/$(date -u '+%Y%m%dT%H%M%SZ')"
    KEEP_ARGS=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --evidence) EVIDENCE_DIR="${2:-}"; shift 2 ;;
        --keep-emulators) KEEP_ARGS+=(--keep-emulators); shift ;;
        *)
          echo "$LOG_PREFIX ERROR: unknown option '$1'" >&2
          exit 3
          ;;
      esac
    done
    if [ -z "$EVIDENCE_DIR" ]; then
      echo "$LOG_PREFIX ERROR: --evidence needs a value" >&2
      exit 3
    fi
    mkdir -p "$EVIDENCE_DIR"
    run "$EVIDENCE_DIR" ${KEEP_ARGS[@]+"${KEEP_ARGS[@]}"}
    rc=$?
    exit "$rc"
    ;;
  *)
    sed -n '2,14p' "${BASH_SOURCE[0]}"
    exit 3
    ;;
esac
