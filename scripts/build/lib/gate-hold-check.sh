#!/bin/bash
# May a heavy job start on this Mac now? Every command that starts one asks first (ENTRY_POINTS in
# gate-hold-check.test.js names them).
#   scripts/build/lib/gate-hold-check.sh               exit 0: start. Exit 3 and one GATE-HOLD line on stderr: do not start.
#   scripts/build/lib/gate-hold-check.sh --pass $$     the same, and on exit 0 it prints the pass of the entry point that asks
# It refuses while a merge gate (kind gate) or a gate session (kind gate-session, scripts/build/gate-hold.sh) holds the
# dev/build lock (flock-unit.sh): a build or a model check beside a gate takes the CPU and the memory that the rows of
# the gate need, and they then fail on load. A push holds the same lock (kind push) and refuses nothing.
# What the holder started may start: the rows of a gate, and the gate runs and the landing push of a session. It is
# known by its ancestor, the pid in the holder record (for a session, in the record of its member lock). No variable
# can say it: gate-runner.js takes the lock settings out of the environment of a row, and pre-push unsets the session
# before it runs the checks.
# A job that runs is never stopped, and it goes on starting its own steps: an entry point exports the pass it got as
# PARENTODO_DEV_LOCK_HOLD_PASSED, and a step below it starts on that pass.
# Only an entry point gets a pass, and only for itself: the process that starts this check, running one of those scripts.
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/flock-unit.sh"
field() { sed -n "s/^$1=//p" <<<"$2"; }
runs_under() {
  local at=$$
  while [ "${at:-1}" -gt 1 ]; do
    [ "$at" != "$1" ] || return 0
    at="$(ps -o ppid= -p "$at" 2>/dev/null | tr -d ' ')" || at=""
  done
  return 1
}
is_entry_point() { [[ "$(ps -o args= -p "$1" 2>/dev/null)" =~ (^|[ /])(build-slot|local-build|xcodebuild-test|run-checks)\.sh( |$) ]]; }
pass_file() { printf '%s.hold.%s\n' "$(_lock_member='' lock_path)" "$1"; }
# ps prints the start time in the zone and the language of its caller, and a step of the job may run under others.
started() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null || true; }

# A merge gate row (MERGE_GATE=true) counts no pass; its rows start by their ancestor, the gate.
pass_holds() {
  [ "${MERGE_GATE:-}" != true ] || return 1
  [[ "$1" =~ ^([0-9]+):([0-9a-f]+)$ ]] || return 1
  local of="${BASH_REMATCH[1]}" nonce="${BASH_REMATCH[2]}"
  [ "$(cat "$(pass_file "$of")" 2>/dev/null)" = "$nonce $(started "$of")" ] && is_entry_point "$of" && runs_under "$of"
}
mint_pass() {
  [ "$1" = "$PPID" ] && is_entry_point "$1" || return 0
  local old nonce
  for old in "$(pass_file "")"*; do
    kill -0 "${old##*.}" 2>/dev/null || rm -f "$old"
  done
  nonce="$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
  (umask 077; printf '%s %s\n' "$nonce" "$(started "$1")" > "$(pass_file "$1")") 2>/dev/null && printf '%s:%s\n' "$1" "$nonce"
}

job=""
[ "${1:-}" != --pass ] || job="${2:-}"
pass="${PARENTODO_DEV_LOCK_HOLD_PASSED:-}"
if pass_holds "$pass"; then
  [ -z "$job" ] || printf '%s\n' "$pass"
  exit 0
fi

record="$(lock_holder)" || record=""
case "$(field kind "$record")" in
  gate) runs="$record" ;;
  gate-session) runs="$(_lock_member=session lock_holder)" || runs="" ;;
  *) record="" ;;
esac
if [ -n "$record" ] && ! runs_under "$(field pid "$runs")"; then
  # A session writes when it began; a gate does not, and the record it wrote when it took the lock is that old.
  since="$(perl -MPOSIX -e 'print strftime("%Y-%m-%d %H:%M:%S", localtime($ARGV[0] || (stat $ARGV[1])[9]))' "$(field since "$record")" "$(lock_path)")"
  echo "GATE-HOLD: a merge gate session $(field label "$record") holds the M4 (holder $(field cwd "$record"), since $since); wait for GATE DONE. Fix: rerun after scripts/build/gate-running.sh exits 1" >&2
  exit 3
fi

mint_pass "$job" || true
