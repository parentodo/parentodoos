#!/bin/bash
# Fails when a recording breaks the one-recorder-per-simulator contract.
set -uo pipefail

ROOT="${PARENTODO_RECORD_ROOT:-/tmp/parentodo-record}"
REPO_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
failures=0

report() { printf '[recorder-hygiene] %s %s\n' "$1" "$2"; }
fail() { report FAIL "$1"; failures=$((failures + 1)); }
ok() { report ok "$1"; }

live=$(ps -axo pid,command \
  | grep 'simctl io .*recordVideo' \
  | grep -v 'check-recorder-hygiene.sh' \
  | grep -v 'grep ' || true)

if [ -z "$live" ]; then
  ok "no live recorder"
else
  count=$(printf '%s\n' "$live" | wc -l | tr -d ' ')
  printf '%s\n' "$live" | while IFS= read -r entry; do
    pid=$(printf '%s' "$entry" | awk '{print $1}')
    udid=$(printf '%s' "$entry" | grep -oE '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}' | sed -n 1p)
    locked=0
    for lock in "$ROOT"/*.lock; do
      [ -e "$lock" ] || continue
      if [ "$(cat "$lock" 2>/dev/null || true)" = "$pid" ]; then locked=1; fi
    done
    if [ "$locked" -eq 1 ]; then
      report ok "recorder pid $pid holds a record-proof slot"
    else
      report FAIL "recorder pid $pid on ${udid:-unknown udid} was started outside record-proof.sh"
    fi
  done
  unlocked=$(printf '%s\n' "$live" | while IFS= read -r entry; do
    pid=$(printf '%s' "$entry" | awk '{print $1}')
    found=0
    for lock in "$ROOT"/*.lock; do
      [ -e "$lock" ] || continue
      [ "$(cat "$lock" 2>/dev/null || true)" = "$pid" ] && found=1
    done
    [ "$found" -eq 0 ] && echo x
  done | wc -l | tr -d ' ')
  [ "$unlocked" -gt 0 ] && failures=$((failures + unlocked))
  if [ "$count" -gt 1 ]; then
    fail "$count recorders are running at once; one simulator may have only one"
  fi
fi

offenders=$(grep -rln 'simctl io .*recordVideo' "$REPO_DIR/scripts" 2>/dev/null | grep -v 'record-proof.sh' | grep -v 'record-proof-frame.swift' | grep -v 'check-recorder-hygiene.sh' || true)  # early-exit-ok: grep -l reads files and stops per file, not on the pipe
if [ -n "$offenders" ]; then
  printf '%s\n' "$offenders" | while IFS= read -r file; do
    [ -n "$file" ] || continue
    report FAIL "$(basename "$file") calls simctl io recordVideo directly; use scripts/dev/record-proof.sh"
  done
  failures=$((failures + $(printf '%s\n' "$offenders" | wc -l | tr -d ' ')))
else
  ok "no repository script records outside record-proof.sh"
fi

if [ "$failures" -gt 0 ]; then
  report summary "refusals=$failures"
  exit 2
fi
report summary "refusals=0"
exit 0
