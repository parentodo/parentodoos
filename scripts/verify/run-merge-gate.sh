#!/bin/bash -p
# Runs the merge gate this lane's diff needs (the tier tool of the base decides: t0, t1, t2, design, full or
# calendar; a harness range takes the harness gate, a mixed range the harness plus product rows) and, when every row
# passes, records the stamp for merge-gate.js: refs/gates/<kind>/<tree>, and for t0 to t2 and harness
# refs/gates/<kind>/<tree>/<base sha>. A direct commit on dev/build is gated there with --base <its parent>.
#   scripts/verify/run-merge-gate.sh [--base dev/build] [--delta <gated-head>] [--push] [--session <label>]
# --delta <gated-head>: reuse the passing gate stamp of the parent commit (parent..HEAD is the delta) and run only the
# rows the delta can affect. The selector and the runner come from the parent's copy of scripts/verify, never the head's.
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
delta=""
push=()
session=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a branch}"; shift 2 ;;
    --delta) delta="${2:?--delta needs the gated parent commit}"; shift 2 ;;
    --push) push=(--push); shift ;;
    --session) session="${2:?--session needs the label of the gate session}"; shift 2 ;;
    *) echo "run-merge-gate: unknown option '$1'. Fix: use --base <branch>, --delta <gated-head>, --push or --session <label>. To get the gate records another Mac pushed, run scripts/verify/fetch-gate-stamps.sh." >&2; exit 2 ;;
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
parent_copy=""
completed=false; trap 'exit_status=$?; rm -f "$tier_record"; [ -z "$parent_copy" ] || rm -rf "$parent_copy"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
# The delta selector and runner must be the parent commit's own copy: a head that plants a weaker selector or runner
# changes nothing here. The rows themselves run in this worktree. A copy that cannot be extracted, or that predates
# --delta-plan or --delta, falls back to the whole-range plan from that copy when it is usable, else from this tree.
gate_runner="scripts/verify/gate-runner.js"
runner_args=(--base "$base")
if [ -n "$delta" ]; then
  parent_copy="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-delta-copy.XXXXXX")"
  if GIT_NO_REPLACE_OBJECTS=1 git archive --format=tar "$delta" -- scripts/verify scripts/build/lib 2>/dev/null | tar -xf - -C "$parent_copy" 2>/dev/null \
    && [ -f "$parent_copy/scripts/verify/merge-gate.js" ] && [ -f "$parent_copy/scripts/verify/gate-runner.js" ]; then
    m4_rule="$parent_copy/scripts/build/lib/m4-simulator.sh"
    [ -f "$m4_rule" ] || m4_rule="$root/scripts/build/lib/m4-simulator.sh"
    if ! grep -q 'machineProblem' "$parent_copy/scripts/verify/gate-runner.js" && ! (. "$m4_rule" && machine_is_m4); then
      echo "run-merge-gate: no row ran, because this Mac is not the M4 and the parent copy at ${delta:0:12} has no machine rule in gate-runner.js, so it would run app rows here. Fix: run this gate on the M4, or pass a --delta parent that holds the machine rule." >&2
      exit 2
    fi
    if grep -q -- '--delta-plan' "$parent_copy/scripts/verify/merge-gate.js" && grep -q -- '--delta' "$parent_copy/scripts/verify/gate-runner.js"; then
      gate_runner="$parent_copy/scripts/verify/gate-runner.js"
      runner_args=(--delta "$delta" --base "$base")
    else
      echo "run-merge-gate: delta selection unavailable: the parent copy at ${delta:0:12} lacks --delta-plan or --delta, so the whole-range gate runs from that copy."
      gate_runner="$parent_copy/scripts/verify/gate-runner.js"
    fi
  else
    rm -rf "$parent_copy"
    parent_copy=""
    echo "run-merge-gate: delta selection unavailable: the parent copy at ${delta:0:12} could not be extracted, so the whole-range gate runs from this tree."
  fi
fi
# Not exec: this shell keeps the lock for the push of the tier record. gate-runner.js runs beside it, so that a signal sent to this
# script reaches it at once (bash runs a trap only between commands). bash starts such a command with SIGINT and
# SIGQUIT ignored, and the rows would inherit that, so perl sets them back before it becomes node.
perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV or die "run-merge-gate: cannot start node: $!\n"' \
  node "$gate_runner" "${runner_args[@]}" --record-out "$tier_record" &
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
completed=true
