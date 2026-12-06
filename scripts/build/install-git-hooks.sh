#!/bin/sh
# Arms the tracked git hooks. Idempotent; safe to re-run.
#   scripts/install-git-hooks.sh           arm this clone
#   scripts/install-git-hooks.sh --check   exit 1 with a [HOOKS] message when the clone is not armed; changes nothing
#   scripts/install-git-hooks.sh --ensure  arm the clone when it is not armed, print nothing when it is. The Xcode
#                                          build phase "[Hooks] Arm git hooks" and a Claude Code SessionStart hook call
#                                          this, so a fresh clone is armed by its first build or agent session. When this
#                                          file is not in a git checkout (an exported source copy) there is nothing to
#                                          arm: exit 0.
# The clone is the one that holds this file, not the current directory: Claude Code runs hooks in the session's
# current directory, which need not be inside the project.
# A relative core.hooksPath resolves from each worktree's top level, so one setting
# covers every worktree of this clone.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
want=scripts/build/git-hooks
hooks="pre-commit commit-msg pre-merge-commit pre-push post-merge reference-transaction"

check() {
  have=$(git -C "$root" config --get core.hooksPath || true)
  if [ "$have" != "$want" ]; then
    printf '[HOOKS] core.hooksPath is "%s" but must be %s, so commits, merges and pushes in this clone run no checks and no review gate. Fix: run scripts/install-git-hooks.sh\n' "$have" "$want" >&2
    return 1
  fi
  for hook in $hooks; do
    if [ ! -x "$root/$want/$hook" ]; then
      printf '[HOOKS] %s/%s is missing or not executable, so git skips it. Fix: run scripts/install-git-hooks.sh (a missing file: git checkout -- %s)\n' "$want" "$hook" "$want" >&2
      return 1
    fi
  done
}

arm() {
  for hook in $hooks; do
    chmod +x "$root/$want/$hook"
  done
  git -C "$root" config core.hooksPath "$want"
}

case "${1:-}" in
  --ensure)
    [ $# -eq 1 ] || { printf 'usage: install-git-hooks.sh [--check|--ensure]\n' >&2; exit 2; }
    root=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null) || exit 0
    ! check 2>/dev/null || exit 0
    if ! arm || ! check; then
      printf 'error: [HOOKS] the git hooks of this clone could not be armed, so commits and pushes would run no checks. Fix: run scripts/install-git-hooks.sh in Terminal and read its error.\n' >&2
      exit 1
    fi
    printf 'note: [HOOKS] armed the git hooks of this clone (core.hooksPath=%s).\n' "$want"
    ;;
  --check)
    [ $# -eq 1 ] || { printf 'usage: install-git-hooks.sh [--check|--ensure]\n' >&2; exit 2; }
    root=$(git -C "$here" rev-parse --show-toplevel)
    check
    ;;
  "")
    root=$(git -C "$here" rev-parse --show-toplevel)
    arm
    printf 'core.hooksPath=%s (%s active)\n' "$want" "$hooks"
    ;;
  *) printf 'usage: install-git-hooks.sh [--check|--ensure]\n' >&2; exit 2 ;;
esac
