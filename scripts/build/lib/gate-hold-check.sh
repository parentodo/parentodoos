#!/bin/bash
# May a heavy job start on this Mac now? Every command that starts one asks first: build-slot.sh acquire and run,
# xcodebuild-test.sh, local-build.sh, run-checks.sh --all and check-formal-model.js.
#   scripts/build/lib/gate-hold-check.sh     exit 0: start. Exit 3 and one GATE-HOLD line on stderr: do not start.
# It refuses while a merge gate (kind gate) or a gate session (kind gate-session, scripts/build/gate-hold.sh) holds the
# dev/build lock (flock-unit.sh): a build or a model check beside a gate takes the CPU and the memory that the rows of
# the gate need, and they then fail on load. A push holds the same lock (kind push) and refuses nothing.
# What the holder started may start: the rows of a gate, and the gate runs and the landing push of a session. It is
# known by its ancestor, the pid in the holder record (for a session, in the record of its member lock). No variable
# can say it: gate-runner.js takes the lock settings out of the environment of a row, and pre-push unsets the session
# before it runs the checks.
# A job that runs is never stopped, and it goes on starting its own steps: the caller exports
# PARENTODO_DEV_LOCK_HOLD_PASSED after exit 0, and this script passes when it is set. The agent command guard refuses
# every PARENTODO_DEV_LOCK_* setting in a command, this one too.
set -euo pipefail

[ -z "${PARENTODO_DEV_LOCK_HOLD_PASSED:-}" ] || exit 0
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/flock-unit.sh"
record="$(lock_holder)" || exit 0
field() { sed -n "s/^$1=//p" <<<"$2"; }
case "$(field kind "$record")" in
  gate) runs="$record" ;;
  gate-session) runs="$(_lock_member=session lock_holder)" || runs="" ;;
  *) exit 0 ;;
esac
started_by="$(field pid "$runs")"
at=$$
while [ -n "$started_by" ] && [ "${at:-1}" -gt 1 ]; do
  [ "$at" != "$started_by" ] || exit 0
  at="$(ps -o ppid= -p "$at" 2>/dev/null | tr -d ' ')" || at=""
done
# A session writes when it began; a gate does not, and the record it wrote when it took the lock is that old.
since="$(perl -MPOSIX -e 'print strftime("%Y-%m-%d %H:%M:%S", localtime($ARGV[0] || (stat $ARGV[1])[9]))' "$(field since "$record")" "$(lock_path)")"
echo "GATE-HOLD: a merge gate session $(field label "$record") holds the M4 (holder $(field cwd "$record"), since $since); wait for GATE DONE. Fix: rerun after scripts/build/gate-running.sh exits 1" >&2
exit 3
