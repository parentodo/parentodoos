#!/bin/bash -p
# Runs the merge gate this lane's diff needs (the tier tool of the base decides: t0, t1, t2, design, full or
# calendar; a harness range takes the harness gate, a mixed range the harness plus product rows) and, when every row
# passes, records the stamp for merge-gate.js: refs/gates/<kind>/<tree>, and for t0 to t2 and harness
# refs/gates/<kind>/<tree>/<base sha>. A direct commit on dev/build is gated there with --base <its parent>.
#   scripts/verify/run-merge-gate.sh [--base dev/build] [--push] [--session <label>]
# Run it in the lane worktree after 'git merge dev/build', on a clean tree. gate-runner.js runs the rows one at a
# time, except a row diff-risk.js AFTER orders after another, and logs each row to its own
# file. Every row runs, also one that passed on this tree before. It starts again in the runner env of
# scripts/build/lib/clean-env.allow, so the node, PATH and switches of the caller never reach the gate.
# The gate holds the dev/build lock of this Mac (scripts/build/lib/flock-unit.sh, kind gate) from before the first row
# until this script ends: one gate at a time, and no push beside it. While another gate or a push holds the lock, it
# waits and prints the holder. --push sends the stamp from here, after gate-runner.js has ended and under that same lock.
# --session <label>: this run belongs to the gate session <label> (scripts/build/gate-hold.sh), which holds the lock
# from the first run of a landing to its end. The run then takes that session's member lock, and the session keeps the
# dev/build lock when this run ends, pass or fail.
set -euo pipefail
here="${0%/*}"
[ "$here" != "$0" ] || here=.
# shellcheck source=scripts/build/lib/clean-env.sh
. "$here/../build/lib/clean-env.sh"
clean_env runner "$0" "$@"

base="dev/build"
push=()
session=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a branch}"; shift 2 ;;
    --push) push=(--push); shift ;;
    --session) session="${2:?--session needs the label of the gate session}"; shift 2 ;;
    *) echo "run-merge-gate: unknown option '$1'. Fix: use --base <branch>, --push or --session <label>. To get the gate records another Mac pushed, run scripts/verify/fetch-gate-stamps.sh." >&2; exit 2 ;;
  esac
done

root="$(git rev-parse --show-toplevel)"
cd "$root"
[ -z "$(git status --porcelain)" ] || { echo "run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun." >&2; exit 2; }
. scripts/build/lib/flock-unit.sh
lock_join_session "$session" || exit 2
lock_take gate "run-merge-gate.sh --base $base" || exit 2
# Under the lock of a test this gate does not hold the lock of this Mac, and the check asks that one: a second gate
# takes the same CPU and memory as any other heavy job. 195>&-: the check must not inherit the lock.
bash scripts/build/lib/gate-hold-check.sh 195>&- || exit $?
# The rows run for minutes, and the preflight row refuses a tree without the functions dependencies, which a fresh
# worktree does not have. So install (once per package-lock.json) and link them before any row runs: a missing
# install then fails here, in the first seconds, with its fix, not after the first rows.
# 195>&-: npm must not inherit the lock; a process it leaves behind would hold it after the gate.
if [ -f functions/package.json ] && ! PARENTODO_CHECK_ROOT="$root" scripts/verify/checks.d/50-functions-tests.sh --link 195>&-; then
  echo "run-merge-gate: no row ran, because the functions dependencies are not installed (the lines above name why). Fix: apply the Fix above, then rerun." >&2
  exit 2
fi

tier_record="$(mktemp "${TMPDIR:-/tmp}/parentodo-gate-record.XXXXXX")"
trap 'rm -f "$tier_record"' EXIT
# Not exec: this shell keeps the lock for the push of the tier record. gate-runner.js runs beside it, so that a signal sent to this
# script reaches it at once (bash runs a trap only between commands). bash starts such a command with SIGINT and
# SIGQUIT ignored, and the rows would inherit that, so perl sets them back before it becomes node.
perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV or die "run-merge-gate: cannot start node: $!\n"' \
  node scripts/verify/gate-runner.js --base "$base" --record-out "$tier_record" &
runner=$!
for sig in INT TERM HUP; do trap "kill -s $sig $runner 2>/dev/null || true" "$sig"; done
rc=0
while :; do
  wait "$runner" && rc=0 || rc=$?
  kill -0 "$runner" 2>/dev/null || break
done
[ "$rc" -eq 0 ] || exit "$rc"
if [ -n "${push[*]-}" ]; then
  ref="$(cat "$tier_record")"
  [ -n "$ref" ] || { echo "run-merge-gate: gate-runner.js passed but named no tier record to push, at scripts/verify/run-merge-gate.sh:$LINENO. Fix: rerun the gate; every row runs again." >&2; exit 1; }
  scripts/build/push-std.sh origin "$ref"
  echo "run-merge-gate: on the merging Mac run: scripts/verify/fetch-gate-stamps.sh"
fi
