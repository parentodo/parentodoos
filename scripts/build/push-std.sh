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
# git runs the hooks folder that the config file of this clone names. git config in the environment (GIT_CONFIG_COUNT,
# GIT_CONFIG_KEY_<n>, GIT_CONFIG_VALUE_<n>, GIT_CONFIG_PARAMETERS, GIT_CONFIG_GLOBAL, GIT_CONFIG_SYSTEM,
# GIT_CONFIG_NOSYSTEM) is refused, set or empty: it can name a remote, and the helper that sends it, that the clone does not.
# --receive-pack and --exec are refused: they name the command that receives the push, so it goes where that command
# sends it. pre-push refuses them too, for a git push that this script did not start.
# A GIT_EXEC_PATH that names another folder than the one git keeps its own programs in is refused: git takes
# git-receive-pack from that folder, and puts it first in the PATH of pre-push, so a bash in it runs in place of the hook.
# While a gate or another push holds the lock, it waits and prints the holder. Started by a holder of the lock
# (run-merge-gate.sh --push), it pushes at once under that lock. git push replaces this script's process, so the lock
# lasts exactly as long as the push, also when the caller of this script is gone (a tool call that timed out).
set -euo pipefail

session=""
lead=""
while :; do
  case "${1:-}" in
    --session) session="${2:?push-std: --session needs the label of the gate session}"; shift 2 ;;
    --lead-dev-build) lead="${2:?push-std: --lead-dev-build needs the full commit id of the local dev/build}"; shift 2 ;;
    *) break ;;
  esac
done

[ -z "$lead" ] || [[ "$lead" =~ ^[0-9a-fA-F]+$ ]] || { echo "push-std: --lead-dev-build needs the commit id of the local dev/build, and what it got holds something other than hex digits, so it would add lines to the lock record, at scripts/build/push-std.sh:$LINENO. Fix: run git rev-parse dev/build and pass that id." >&2; exit 2; }

for arg in "$@"; do
  case "$arg" in
    --no-ver|--no-veri|--no-verif|--no-verify)
      echo "push-std: $arg skips the git hooks, which are the only checks between a lane and dev/build, at scripts/build/push-std.sh:$LINENO. Fix: run scripts/verify/run-checks.sh --commit HEAD to see the failing check, apply its Fix line, then push without $arg." >&2
      exit 2 ;;
    --rece*|--e|--ex|--exe|--exec|--e=*|--ex=*|--exe=*|--exec=*)
      echo "push-std: ${arg%%=*} names the command that receives this push, so the push goes where that command sends it and not to the remote that pre-push judges, at scripts/build/push-std.sh:$LINENO. Fix: push without ${arg%%=*}: scripts/build/push-std.sh -u origin HEAD" >&2
      exit 2 ;;
    --m|--mi|--mir|--mirr|--mirro|--mirror)
      echo "push-std: $arg sends every ref of this clone and deletes the others on the remote, dev/build and main too, and only the lead pushes those, at scripts/build/push-std.sh:$LINENO. Fix: name the branch you push: scripts/build/push-std.sh -u origin HEAD" >&2
      exit 2 ;;
  esac
done

# These name the repository, the worktree or the git config of the push.
for name in GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_NOSYSTEM $(compgen -v GIT_CONFIG_KEY_ || true) $(compgen -v GIT_CONFIG_VALUE_ || true); do
  [ -z "${!name+set}" ] || { echo "push-std: $name is set in the environment, and git takes the repository, the worktree or the config of this push from it, at scripts/build/push-std.sh:$LINENO. Fix: unset $name, cd into the worktree you push from, then push again." >&2; exit 2; }
done
# -c is the last config git reads, so the hooks folder of the push is this one.
hooks="$(git config --local --get core.hooksPath 2>/dev/null || true)"
[ -n "$hooks" ] || { echo "push-std: the config file of this clone names no hooks folder (core.hooksPath), so the push would run no check, at scripts/build/push-std.sh:$LINENO. Fix: scripts/install-git-hooks.sh, then push again." >&2; exit 2; }

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/flock-unit.sh"
! own="$(git_programs_moved)" || { echo "push-std: GIT_EXEC_PATH names $GIT_EXEC_PATH, and git's own programs are in $own, so this push would run the git-receive-pack, the git and the bash of that folder, and with them a receive side and hooks that are not this clone's, at scripts/build/push-std.sh:$LINENO. Fix: unset GIT_EXEC_PATH, then push again." >&2; exit 2; }
lock_join_session "$session" || exit $?
[ -n "$session" ] || lock_adopt_member || true
took=false
lock_mine || { lock_take push "git push $*" || exit $?; took=true; }
if [ -n "$lead" ]; then
  [ "$took" = true ] || { echo "push-std: --lead-dev-build runs under a lock that this push did not take, so the lead's id would go into the record of a gate or another push, at scripts/build/push-std.sh:$LINENO. Fix: run it by itself, not from a gate or a command that holds the lock." >&2; exit 2; }
  # Into the record of the lock this push took and holds: pre-push reads it from the lock it proved by its fd.
  printf 'lead=%s\n' "$lead" >> "$(lock_path)"
fi
exec git -c core.hooksPath="$hooks" push "$@"
