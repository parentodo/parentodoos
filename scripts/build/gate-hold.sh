#!/bin/bash
# A gate session: one landing holds the dev/build lock of this Mac (lib/flock-unit.sh, kind gate-session) from before
# its first merge gate run until GATE DONE, across a failed run and its rerun. Without it the lock is free between two
# runs, gate-running.sh says "no gate", and lanes push and start builds in that gap (train C, 2026-11-27).
#   scripts/build/gate-hold.sh start <label>      take the lock and hold it; this process IS the holder and does not return
#   scripts/build/gate-hold.sh done <label>       GATE DONE, the landing passed: release
#   scripts/build/gate-hold.sh abandon <label>    GATE DONE, the landing is given up: release
#   scripts/build/gate-hold.sh status             holder, label and age; exit 0 while a session holds, 1 when none does
# The land lane runs "start" as a background task of its session, where the owner sees it and can stop it; no nohup.
# Inside the session it runs scripts/verify/run-merge-gate.sh --session <label> and pushes the landing with
# scripts/build/push-std.sh --session <label>. Every other gate and push waits and prints this holder.
# The session belongs to the worktree that started it: start, done and abandon run there, and so do its gate runs and
# its push. From another worktree they are refused and name that worktree.
# The lock is the holder's open file: when the holder dies, the kernel frees it. The holder (lib/gate-hold-holder.pl)
# keeps it through SIGTERM, SIGHUP and SIGINT while a gate run or a push of the session runs; SIGKILL frees it at once,
# under a running gate too. Nothing frees a hold by its age; status reports one older than
# PARENTODO_GATE_HOLD_WARN_HOURS (12).
set -euo pipefail

usage() {
  echo "gate-hold: $1, at scripts/build/gate-hold.sh:$2. Fix: use start <label>, done <label>, abandon <label> or status; a label is letters, digits, '.', '_' and '-' (train-c)." >&2
  exit 2
}
verb="${1:-}"
label="${2:-}"
case "$verb" in
  start|done|abandon) [[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || usage "'$verb' needs a label" "$LINENO" ;;
  status) ;;
  *) usage "unknown command '$verb'" "$LINENO" ;;
esac

lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"
. "$lib/flock-unit.sh"

case "$verb" in
  start)
    if lock_session "$label"; then
      echo "gate-hold: the gate session '$label' already holds $(lock_path), at scripts/build/gate-hold.sh:$LINENO. Fix: use it (scripts/build/gate-hold.sh status), or end it with done or abandon first." >&2
      exit 3
    fi
    # The record takes its cwd from here: the top of the worktree, the one name every command of the landing can compare.
    top="$(lock_worktree)" || top=""
    [ -n "$top" ] || { echo "gate-hold: 'start' must run in the worktree of the landing, and $PWD is in no git worktree, at scripts/build/gate-hold.sh:$LINENO. Fix: cd to the land worktree, then run it again." >&2; exit 2; }
    cd "$top"
    lock_take gate-session "$label" || exit 2
    printf 'since=%s\n' "$(date +%s)" >> "$(lock_path)"
    echo "gate-hold: session '$label' holds $(lock_path) (pid $$). Run the gate with scripts/verify/run-merge-gate.sh --session $label, push the landing with scripts/build/push-std.sh --session $label, and end with scripts/build/gate-hold.sh done $label (or abandon $label)."
    # exec: the holder is this pid, the one in the record, and it starts no process that could keep the lock after it.
    GATE_HOLD_MEMBER_LOCK="$(_lock_member="$label" lock_path)" exec perl "$lib/gate-hold-holder.pl" "$label"
    ;;
  done|abandon)
    if ! lock_session "$label"; then
      echo "gate-hold: no gate session '$label' holds $(lock_path), at scripts/build/gate-hold.sh:$LINENO. Fix: nothing to release; scripts/build/gate-hold.sh status shows who holds the lock." >&2
      exit 1
    fi
    lock_session_here "$label" "run scripts/build/gate-hold.sh $verb $label in that worktree." || exit 1
    holder="$(lock_holder | sed -n 's/^pid=//p')"
    # The release holds the member lock: no gate run or push of the session runs now, and one that waits for its turn
    # finds the session ended and stops (lock_take).
    _lock_member="$label"
    if ! PARENTODO_DEV_LOCK_WAIT_SECONDS=0 lock_take release "gate-hold.sh $verb $label"; then
      echo "gate-hold: a gate run or a push of the session '$label' still runs (named above), so '$verb' would let other pushes run beside it, at scripts/build/gate-hold.sh:$LINENO. Fix: wait until it has ended, or stop it, then run this again." >&2
      exit 1
    fi
    [ "$verb" = done ] && signal=USR1 || signal=USR2
    kill -s "$signal" "$holder"
    while lock_session "$label"; do sleep 0.1; done
    echo "gate-hold: session '$label' released ($verb); $(_lock_member='' lock_path) is free."
    ;;
  status)
    record="$(lock_holder)" || record=""
    if ! grep -qx 'kind=gate-session' <<<"$record"; then
      echo "gate-hold: no gate session holds $(lock_path)."
      [ -z "$record" ] || printf 'The lock is held by:\n%s\n' "$record"
      exit 1
    fi
    field() { sed -n "s/^$1=//p" <<<"$record"; }
    since="$(field since)"
    # The holder writes its start time after the record; until then the lock is already its own.
    if [ -z "$since" ]; then
      echo "gate-hold: session '$(field label)' is starting: pid $(field pid), cwd $(field cwd) holds $(lock_path)."
      exit 0
    fi
    age=$(( $(date +%s) - since ))
    echo "gate-hold: session '$(field label)' holds $(lock_path): pid $(field pid), cwd $(field cwd), held for $(( age / 3600 ))h $(( age % 3600 / 60 ))m."
    warn="${PARENTODO_GATE_HOLD_WARN_HOURS:-12}" # bound-ok: only adds a line to the report, frees nothing
    if [ "$age" -ge $(( warn * 3600 )) ]; then
      echo "gate-hold: this hold is older than ${warn}h. Check that its landing still runs; if it does not, release it with scripts/build/gate-hold.sh abandon $(field label), run in $(field cwd)."
    fi
    ;;
esac
