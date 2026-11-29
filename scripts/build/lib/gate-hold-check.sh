#!/bin/bash
# May a heavy job start on this Mac now? Every command that starts one asks first (ENTRY_POINTS in
# gate-hold-check.test.js names them).
#   scripts/build/lib/gate-hold-check.sh      exit 0: start. Exit 3 and one GATE-HOLD line on stderr: do not start.
# It refuses while a merge gate (kind gate) or a gate session (kind gate-session, scripts/build/gate-hold.sh) holds the
# dev/build lock of this Mac (flock-unit.sh): a build or a model check beside a gate takes the CPU and the memory that
# the rows of the gate need, and they then fail on load. A push holds the same lock (kind push) and refuses nothing.
# PARENTODO_DEV_LOCK_PATH adds the lock of a test to the question; the lock of this Mac is always asked.
# Two things start beside a holder. The process table says both, and no variable says either:
#   - what the holder started: the rows of a gate, and the gate runs and the landing push of a session. The pid in the
#     holder record (for a session, in the record of its member lock) is an ancestor of the asker.
#   - a step of a job that ran before the holder did, because a job that runs is never stopped: an ancestor of the
#     asker is an entry point (bash running scripts/build/build-slot.sh, local-build.sh or xcodebuild-test.sh, or
#     scripts/verify/run-checks.sh) that started before the holder.
# The holder record is text in the lock file. Who rewrites that file forges the pid, so the Bash guard keeps commands
# off it (DEV-LOCK-TAMPER).
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/flock-unit.sh"
field() { sed -n "s/^$1=//p" <<<"$2" | sed -n 1p; }
parent() { ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '; }
runs_under() {
  local at=$$
  while [ "${at:-1}" -gt 1 ]; do
    [ "$at" != "$1" ] || return 0
    at="$(parent "$at")" || at=""
  done
  return 1
}
# The script that bash runs, in a scripts/build or scripts/verify folder: a command line that only names one
# ("bash -c '...' local-build.sh") or a file of that name elsewhere is no entry point.
ENTRY_POINT='^([^ ]*/)?bash ([^ ]*/)?scripts/(build|verify)/(build-slot|local-build|xcodebuild-test|run-checks)\.sh( |$)'
is_entry_point() { [[ "$(ps -ww -o args= -p "$1" 2>/dev/null)" =~ $ENTRY_POINT ]]; }
# started <pid>: the second the kernel started it. ps prints that in the zone and the language of its caller.
started() {
  local at
  at="$(LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null)" && [ -n "$at" ] && LC_ALL=C date -j -u -f '%a %b %d %T %Y' "${at%"${at##*[! ]}"}" +%s 2>/dev/null
}
# True when an entry point above this check started before <second>. The same second is not before.
job_older_than() {
  local at=$$ began
  while [ "${at:-1}" -gt 1 ]; do
    if is_entry_point "$at"; then
      began="$(started "$at")" || began=""
      [ -z "$began" ] || [ "$began" -ge "$1" ] || return 0
    fi
    at="$(parent "$at")" || at=""
  done
  return 1
}

while read -r lock; do
  record="$(lock_holder_at "$lock")" || continue
  case "$(field kind "$record")" in
    gate) runs="$record" ;;
    gate-session) runs="$(lock_holder_at "$lock.session")" || runs="" ;;
    *) continue ;;
  esac
  ! runs_under "$(field pid "$runs")" || continue
  # A record from a checkout older than the since line: the taker wrote the file when it took the lock.
  since="$(field since "$record")"
  [[ "$since" =~ ^[0-9]+$ ]] || since="$(stat -f %m "$lock")"
  # The holder began no later than the kernel started its pid, whatever the record says: a since rewritten into the
  # future admits nothing. Without that start time (the pid is gone) no job counts as older.
  began="$(started "$(field pid "$record")")" || began=""
  if [ -n "$began" ]; then
    [ "$began" -lt "$since" ] || began="$since"
    ! job_older_than "$began" || continue
  fi
  echo "GATE-HOLD: a merge gate session $(field label "$record") holds the M4 (holder $(field cwd "$record"), since $(date -r "$since" '+%Y-%m-%d %H:%M:%S')); wait for GATE DONE. Fix: rerun after scripts/build/gate-running.sh exits 1" >&2
  exit 3
done < <(lock_checked)
