#!/bin/bash
# The way to push from this clone. It holds the dev/build lock of this Mac (lib/flock-unit.sh) while git push runs, so a
# push never runs beside a merge gate or another push. pre-push refuses a push that does not hold that lock.
#   scripts/build/push-std.sh <the arguments of git push>        scripts/build/push-std.sh -u origin HEAD
# While a gate or another push holds the lock, it waits and prints the holder. Started by a holder of the lock
# (run-merge-gate.sh --push), it pushes at once under that lock. git push replaces this script's process, so the lock
# lasts exactly as long as the push, also when the caller of this script is gone (a tool call that timed out).
set -euo pipefail

for arg in "$@"; do
  case "$arg" in
    --no-ver|--no-veri|--no-verif|--no-verify)
      echo "push-std: $arg skips the git hooks, which are the only checks between a lane and dev/build, at scripts/build/push-std.sh:$LINENO. Fix: run scripts/verify/run-checks.sh --commit HEAD to see the failing check, apply its Fix line, then push without $arg." >&2
      exit 2 ;;
  esac
done

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/flock-unit.sh"
lock_mine || lock_take push "git push $*" || exit $?
exec git push "$@"
