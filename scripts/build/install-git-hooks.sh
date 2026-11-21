#!/bin/sh
# Arms the tracked git hooks. Idempotent; safe to re-run.
#   scripts/install-git-hooks.sh           arm this clone
#   scripts/install-git-hooks.sh --check   exit 1 with a [HOOKS] message when the clone is not armed; changes nothing,
#                                          so a Claude Code SessionStart hook or a build script can call it
# A relative core.hooksPath resolves from each worktree's top level, so one setting
# covers every worktree of this clone.
set -eu

want=scripts/build/git-hooks
hooks="pre-commit commit-msg pre-merge-commit pre-push post-merge"
root=$(git rev-parse --show-toplevel)

if [ "${1:-}" = "--check" ]; then
  have=$(git -C "$root" config --get core.hooksPath || true)
  if [ "$have" != "$want" ]; then
    printf '[HOOKS] core.hooksPath is "%s" but must be %s, so commits, merges and pushes in this clone run no checks and no review gate. Fix: run scripts/install-git-hooks.sh\n' "$have" "$want" >&2
    exit 1
  fi
  for hook in $hooks; do
    if [ ! -x "$root/$want/$hook" ]; then
      printf '[HOOKS] %s/%s is missing or not executable, so git skips it. Fix: run scripts/install-git-hooks.sh (a missing file: git checkout -- %s)\n' "$want" "$hook" "$want" >&2
      exit 1
    fi
  done
  exit 0
fi
[ $# -eq 0 ] || { printf 'usage: install-git-hooks.sh [--check]\n' >&2; exit 2; }

for hook in $hooks; do
  chmod +x "$root/$want/$hook"
done
git -C "$root" config core.hooksPath "$want"
printf 'core.hooksPath=%s (%s active)\n' "$want" "$hooks"
