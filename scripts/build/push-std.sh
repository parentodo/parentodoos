#!/bin/bash
# The way to push from this clone. It holds the dev/build lock of this Mac (lib/flock-unit.sh) while git push runs, so a
# push never runs beside a merge gate or another push. pre-push refuses a push that does not hold that lock.
#   scripts/build/push-std.sh <the arguments of git push>        scripts/build/push-std.sh -u origin HEAD
#   scripts/build/push-std.sh --session <label> <the arguments of git push>
#     the landing push of the gate session <label> (scripts/build/gate-hold.sh): it does not wait for that session
#   scripts/build/push-std.sh --lead-dev-build <commit id> <remote> dev/build
#     the lead's push of dev/build. pre-push refuses every other push to dev/build or main: a lane hands its work to
#     the lead. <commit id> is the full id of the local dev/build, written out, and the push must send that commit, so
#     what lands is the commit the lead looked at. It stops a mistake; it proves nothing about who runs it.
# While a gate or another push holds the lock, it waits and prints the holder. Started by a holder of the lock
# (run-merge-gate.sh --push), it pushes at once under that lock. git push replaces this script's process, so the lock
# lasts exactly as long as the push, also when the caller of this script is gone (a tool call that timed out).
set -euo pipefail

# Only --lead-dev-build sets it: a value left in the environment is no override.
unset PARENTODO_DEV_LOCK_LEAD_PUSH
refuse_git_config_from_env() {
  local name
  for name in $(compgen -e); do
    case "$name" in
      GIT_CONFIG_COUNT|GIT_CONFIG_PARAMETERS|GIT_CONFIG_KEY_*|GIT_CONFIG_VALUE_*)
        echo "push-std: $name is set in the environment, and git reads its config from it, core.hooksPath too, so this push could skip the git hooks, at scripts/build/push-std.sh:$LINENO. Fix: unset $name, then push again." >&2
        exit 2 ;;
    esac
  done
}
refuse_git_config_from_env
while :; do
  case "${1:-}" in
    --session) export PARENTODO_DEV_LOCK_SESSION="${2:?push-std: --session needs the label of the gate session}"; shift 2 ;;
    --lead-dev-build) export PARENTODO_DEV_LOCK_LEAD_PUSH="${2:?push-std: --lead-dev-build needs the full commit id of the local dev/build}"; shift 2 ;;
    *) break ;;
  esac
done

for arg in "$@"; do
  case "$arg" in
    --no-ver|--no-veri|--no-verif|--no-verify)
      echo "push-std: $arg skips the git hooks, which are the only checks between a lane and dev/build, at scripts/build/push-std.sh:$LINENO. Fix: run scripts/verify/run-checks.sh --commit HEAD to see the failing check, apply its Fix line, then push without $arg." >&2
      exit 2 ;;
    --m|--mi|--mir|--mirr|--mirro|--mirror)
      echo "push-std: $arg sends every ref of this clone and deletes the others on the remote, dev/build and main too, and only the lead pushes those, at scripts/build/push-std.sh:$LINENO. Fix: name the branch you push: scripts/build/push-std.sh -u origin HEAD" >&2
      exit 2 ;;
  esac
done

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/flock-unit.sh"
lock_join_session || exit $?
lock_mine || lock_take push "git push $*" || exit $?
exec git push "$@"
