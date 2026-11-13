#!/bin/sh
# Installs the tracked git hooks. Idempotent; safe to re-run.
#   scripts/install-git-hooks.sh
# A relative core.hooksPath resolves from each worktree's top level, so one setting
# covers every worktree of this clone.
set -eu

root=$(git rev-parse --show-toplevel)
git -C "$root" config core.hooksPath scripts/build/git-hooks
chmod +x "$root/scripts/build/git-hooks/pre-merge-commit"
printf 'core.hooksPath=scripts/build/git-hooks (pre-merge-commit review gate active)\n'
