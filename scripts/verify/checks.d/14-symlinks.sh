#!/usr/bin/env bash
# run-checks: tree
# run-checks: track both
# SYMLINK: the repo tracks symlinks of two shapes only, <dir>/CLAUDE.md -> AGENTS.md and
# .claude/skills/<name> -> ../../.agents/skills/<name> (symlinkProblems in scripts/verify/lib/changed-paths.js).
# Any other link would let a check that reads a folder see a change its targeted run cannot (review r7 of
# hooks-targeted). --staged and --all both read the index of the tree under check, which is what is committed.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
case "${1:-}" in
  --staged|--all) ;;
  *) echo "usage: 14-symlinks.sh --staged|--all" >&2; exit 2 ;;
esac
exec node scripts/verify/lib/changed-paths.js --check-symlinks
