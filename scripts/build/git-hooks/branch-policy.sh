#!/bin/bash -p
# The branch policy, sourced by pre-commit and pre-merge-commit so a clean merge cannot drift from a plain commit.
#   main and dev/build take commits only from the landing tool, which sets PARENTODO_LANDING=1.
#   Every branch but the long-lived prod/build is named (feat|fix|docs|chore|design)/[a-z0-9-]+, or integ/[a-z0-9-]+
#   for a train that collects lanes before dev/build moves to it.
#   A detached HEAD has no name; the push gates judge the ref it reaches.
# Call branch_policy_check <branch> <top>. It exits 1 on a refused commit and returns on an allowed one.
# Bash: the [[ =~ ]] range is codepoint-based, unlike a glob range, which a locale can widen to uppercase and beyond.
branch_policy_check() {
  local branch="${1:-}" top="${2:-}"
  case "$branch" in
    main|dev/build)
      if [ "${PARENTODO_LANDING:-}" != 1 ]; then
        printf 'BRANCH-PROTECTED: this commit is on %s, which takes commits only from the landing tool, and PARENTODO_LANDING=1 is not set, at %s.\n' "$branch" "$top" >&2
        printf 'Fix: commit on a branch named feat/, fix/, docs/, chore/ or design/ and land it through a reviewed merge. The landing tool sets PARENTODO_LANDING=1 for the commits it makes on %s. Do not use --no-verify.\n' "$branch" >&2
        exit 1
      fi ;;
    prod/build|"") ;;
    *)
      [[ "$branch" =~ ^(feat|fix|docs|chore|design|integ)/[a-z0-9-]+$ ]] || {
        printf 'BRANCH-NAME: the branch %s is not in the agreed form ^(feat|fix|docs|chore|design|integ)/[a-z0-9-]+$, so no commit can be made on it, at %s.\n' "$branch" "$top" >&2
        printf 'Fix: rename it with git branch -m <type>/<kebab-name>, where <type> is feat, fix, docs, chore, design or integ and the name holds only lowercase letters, digits and dashes. Do not use --no-verify.\n' >&2
        exit 1
      } ;;
  esac
}
