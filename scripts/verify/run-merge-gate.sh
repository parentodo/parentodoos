#!/bin/bash
# Runs the merge gate this lane's diff needs (scripts/verify/diff-risk.js decides design or
# full) and, when every row passes, records refs/gates/<tier>/<tree> for merge-gate.js.
#   scripts/verify/run-merge-gate.sh [--base dev/build] [--push] [--session <label>]
#   scripts/verify/run-merge-gate.sh --fetch-stamps     get the stamps another Mac sent with --push; runs no row
# Run it in the lane worktree after 'git merge dev/build', on a clean tree. gate-runner.js runs the rows at once,
# except a row diff-risk.js AFTER orders after another (PARENTODO_GATE_JOBS limits them), logs each row to its own
# file and skips rows that passed on this tree before (PARENTODO_GATE_NO_CACHE=1 runs them all).
# The gate holds the dev/build lock of this Mac (scripts/build/lib/flock-unit.sh, kind gate) from before the first row
# until this script ends: one gate at a time, and no push beside it. While another gate or a push holds the lock, it
# waits and prints the holder. --push sends the stamp from here, after gate-runner.js has ended and under that same lock.
# --session <label>: this run belongs to the gate session <label> (scripts/build/gate-hold.sh), which holds the lock
# from the first run of a landing to its end. The run then takes that session's member lock, and the session keeps the
# dev/build lock when this run ends, pass or fail.
set -euo pipefail

base="dev/build"
push=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a branch}"; shift 2 ;;
    --push) push=(--push); shift ;;
    --session) export PARENTODO_DEV_LOCK_SESSION="${2:?--session needs the label of the gate session}"; shift 2 ;;
    --fetch-stamps) exec git fetch origin 'refs/gates/*:refs/gates/*' ;;
    *) echo "run-merge-gate: unknown option '$1'. Fix: use --base <branch>, --push, --session <label> or --fetch-stamps." >&2; exit 2 ;;
  esac
done

root="$(git rev-parse --show-toplevel)"
cd "$root"
[ -z "$(git status --porcelain)" ] || { echo "run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun." >&2; exit 2; }
. scripts/build/lib/flock-unit.sh
lock_join_session || exit 2
lock_take gate "run-merge-gate.sh --base $base" || exit 2
# The rows run for minutes, and the preflight row refuses a tree without the functions dependencies, which a fresh
# worktree does not have. So install (once per package-lock.json) and link them before any row runs: a missing
# install then fails here, in the first seconds, with its fix, not after the first rows.
# 195>&-: npm must not inherit the lock; a process it leaves behind would hold it after the gate.
if [ -f functions/package.json ] && ! PARENTODO_CHECK_ROOT="$root" scripts/verify/checks.d/50-functions-tests.sh --link 195>&-; then
  echo "run-merge-gate: no row ran, because the functions dependencies are not installed (the lines above name why). Fix: apply the Fix above, then rerun." >&2
  exit 2
fi

stamp="$(mktemp "${TMPDIR:-/tmp}/parentodo-gate-stamp.XXXXXX")"
trap 'rm -f "$stamp"' EXIT
# Not exec: this shell keeps the lock for the stamp push. gate-runner.js runs beside it, so that a signal sent to this
# script reaches it at once (bash runs a trap only between commands). bash starts such a command with SIGINT and
# SIGQUIT ignored, and the rows would inherit that, so perl sets them back before it becomes node.
perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV or die "run-merge-gate: cannot start node: $!\n"' \
  node scripts/verify/gate-runner.js --base "$base" --stamp-out "$stamp" &
runner=$!
for sig in INT TERM HUP; do trap "kill -s $sig $runner 2>/dev/null || true" "$sig"; done
rc=0
while :; do
  wait "$runner" && rc=0 || rc=$?
  kill -0 "$runner" 2>/dev/null || break
done
[ "$rc" -eq 0 ] || exit "$rc"
if [ -n "${push[*]-}" ]; then
  ref="$(cat "$stamp")"
  [ -n "$ref" ] || { echo "run-merge-gate: gate-runner.js passed but named no stamp to push, at scripts/verify/run-merge-gate.sh:$LINENO. Fix: rerun; the rows that passed are not run again." >&2; exit 1; }
  scripts/build/push-std.sh origin "$ref"
  echo "run-merge-gate: on the merging Mac run: scripts/verify/run-merge-gate.sh --fetch-stamps"
fi
