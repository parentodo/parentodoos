#!/usr/bin/env bash
# Runs every git-hook check in scripts/verify/checks.d, in name order. Contract: scripts/verify/checks.d/README
#   scripts/verify/run-checks.sh --staged             # pre-commit: the content of the index, which is what the commit will hold
#   scripts/verify/run-checks.sh --commit <rev>       # pre-push: the content of that commit
#   scripts/verify/run-checks.sh --commit-msg <file>  # commit-msg: the checks that read the message, on the content of the index
#   scripts/verify/run-checks.sh --all                # by hand and CI: the files on disk in this checkout
# The first three write that content to a temporary git worktree and run the checks it holds there, so an unstaged
# edit or another checked-out branch cannot change the result.
# Fails closed: a missing checks.d, a file in it that is not a check, a check that is not executable, any exit other
# than 0, and a run of zero checks all fail.
set -euo pipefail

usage() {
  echo "usage: run-checks.sh --staged | --all | --commit <rev> | --commit-msg <file>" >&2
  exit 2
}
refuse() {
  printf '%s\n' "$1" >&2
  exit 1
}

mode="${1:-}"
case "$mode" in
  --staged|--all) [ $# -eq 1 ] || usage ;;
  --commit) { [ $# -eq 2 ] && [ -n "$2" ]; } || usage ;;
  --commit-msg)
    { [ $# -eq 2 ] && [ -f "$2" ]; } || usage
    message="$(cd "$(dirname "$2")" && pwd -P)/${2##*/}" ;;
  *) usage ;;
esac

# The checks verify the repo that holds this runner. Git exports GIT_DIR and GIT_INDEX_FILE to a hook; when another
# repo's hook calls the runner (an absolute core.hooksPath), those would point at that repo's index.
home="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
[ "$(git rev-parse --show-toplevel 2>/dev/null || true)" = "$home" ] || unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
cd "$home"

root="$home"
what="the files on disk"
args=("$mode")
snapshot=""
scratch=""
cleanup() {
  [ -n "$scratch" ] || return 0
  [ -z "$snapshot" ] || git -C "$home" worktree remove --force "$snapshot" >/dev/null 2>&1 || { rm -rf "$snapshot"; git -C "$home" worktree prune >/dev/null 2>&1 || true; }
  rm -rf "$scratch"
}
trap cleanup EXIT

if [ "$mode" != --all ]; then
  scratch="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-checks.XXXXXX")"
  scratch="$(cd "$scratch" && pwd -P)"
  if [ "$mode" = --commit ]; then
    head="$(git rev-parse --verify --quiet "$2^{commit}")" || refuse "RUN-CHECKS: $2 is not a commit in this clone, so its content cannot be checked, at scripts/verify/run-checks.sh:1. Fix: git fetch, then run the same git command again."
    tree="$head^{tree}"
    what="commit ${head:0:12}"
    args=(--all)
  else
    # The index of the commit in progress: "git commit -a" and "git commit <path>" use a temporary one (GIT_INDEX_FILE).
    # The tree is written from a copy, because git write-tree locks the index it reads and git may hold that lock.
    index="${GIT_INDEX_FILE:-$(git rev-parse --git-path index)}"
    [ ! -f "$index" ] || cp "$index" "$scratch/index"
    tree="$(GIT_INDEX_FILE="$scratch/index" git write-tree)" || refuse "RUN-CHECKS: the staged content cannot be read (git write-tree failed, see the line above), at scripts/verify/run-checks.sh:1. Fix: run git status, finish or abort the merge or rebase it names, then commit again."
    head="$(git rev-parse --verify --quiet 'HEAD^{commit}' || true)"
    # A repo with no commit yet: every staged file is new, so the base is an empty commit.
    [ -n "$head" ] || head="$(GIT_AUTHOR_NAME=run-checks GIT_AUTHOR_EMAIL=run-checks@localhost GIT_COMMITTER_NAME=run-checks GIT_COMMITTER_EMAIL=run-checks@localhost \
      git commit-tree "$(git mktree </dev/null)" -m "empty base" </dev/null)"
    what="the staged content"
    [ "$mode" != --commit-msg ] || args=(--commit-msg "$message")
  fi
  # From here every git command is about the snapshot or about the repo as a whole, never the hook's index.
  unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
  snapshot="$scratch/tree"
  git worktree add --quiet --detach --no-checkout "$snapshot" "$head" >&2
  git -C "$snapshot" read-tree "$tree"
  git -C "$snapshot" checkout-index --all --index
  root="$snapshot"
fi

dir="$root/scripts/verify/checks.d"
if [ ! -d "$dir" ]; then
  if [ -n "$snapshot" ]; then
    refuse "RUN-CHECKS: $what has no scripts/verify/checks.d folder, so nothing can be verified, at scripts/verify/checks.d. Fix: bring the checks in with git merge dev/build (a branch older than the checks), or restore them with git checkout dev/build -- scripts/verify/checks.d && git add scripts/verify/checks.d"
  fi
  refuse "RUN-CHECKS: this checkout has no scripts/verify/checks.d folder, so nothing can be verified, at scripts/verify/checks.d. Fix: git checkout -- scripts/verify/checks.d"
fi

ran=0
failed=""
shopt -s nullglob dotglob
for check in "$dir"/*; do
  name="${check##*/}"
  [ "$name" != README ] || continue
  if [[ ! "$name" =~ ^[0-9][0-9]-[a-z0-9-]+\.sh$ ]] || [ ! -f "$check" ]; then
    printf 'RUN-CHECKS: %s is not a check named <NN>-<name>.sh (two digits, a dash, lowercase letters, digits and dashes, then .sh), so it would never run, at scripts/verify/checks.d/%s:1. Fix: rename it to that form, or move it out of checks.d when it is a helper, a fixture or a test.\n' "$name" "$name" >&2
    failed="$failed $name"
    continue
  fi
  if [ ! -x "$check" ]; then
    printf 'RUN-CHECKS: %s is not executable, so it cannot run at scripts/verify/checks.d/%s:1. Fix: chmod +x scripts/verify/checks.d/%s && git add scripts/verify/checks.d/%s\n' "$name" "$name" "$name" "$name" >&2
    failed="$failed $name"
    continue
  fi
  if [ "$mode" = --commit-msg ] && ! sed -n '1,10p' "$check" | grep -qx '# run-checks: commit-msg'; then
    continue
  fi
  ran=$((ran + 1))
  status=0
  # Descriptor 3 is the terminal: a check writes a progress line there before slow work.
  output="$(cd "$root" && PARENTODO_CHECK_ROOT="$root" "$check" "${args[@]}" 3>&2 2>&1)" || status=$?
  if [ "$status" -eq 0 ]; then
    # A pass stays quiet, except for its POLICY lines: what a commit relaxed in a formal model's policy files
    # (review fsched-pins r7) must show in the hook output even when every check passes.
    policy="$(printf '%s\n' "$output" | grep -E '^([A-Z_]+ )?POLICY: ' || true)"
    [ -z "$policy" ] || printf '%s\n' "$policy" >&2
    continue
  fi
  # Messages name files from the top of the repo, never the temporary folder.
  # macOS prints /var for the folder /private/var, so strip both forms.
  strip="$snapshot/"
  bare="${snapshot#/private}/"
  [ -z "$snapshot" ] || output="${output//$strip/}"
  [ -z "$snapshot" ] || output="${output//$bare/}"
  [ -z "$output" ] || printf '%s\n' "$output" >&2
  case "$status" in
    1) [ -n "$output" ] || printf 'RUN-CHECKS: %s failed and printed no reason, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and make the check print what is wrong and how to fix it.\n' "$name" "$name" "$name" "${args[0]}" >&2 ;;
    126|127) printf 'RUN-CHECKS: %s needs a command that is not installed on this machine (the line above names it), at scripts/verify/checks.d/%s:1. Fix: install that command (for example brew install node, or run: make setup INSTALL=1), then run the same git command again.\n' "$name" "$name" >&2 ;;
    *) printf 'RUN-CHECKS: %s ended with exit %s, which is a broken check and not a finding, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and repair the check.\n' "$name" "$status" "$name" "$name" "${args[0]}" >&2 ;;
  esac
  failed="$failed $name"
done

if [ -n "$failed" ]; then
  echo "run-checks: FAILED$failed ($ran checks ran, $mode on $what). Nothing was committed or pushed. Apply each Fix above and run the same git command again." >&2
  exit 1
fi
if [ "$ran" -eq 0 ]; then
  if [ "$mode" = --commit-msg ]; then
    refuse "RUN-CHECKS: no check read the commit message, so nothing was verified, at scripts/verify/checks.d. Fix: restore the message checks with git checkout dev/build -- scripts/verify/checks.d/80-commit-subject.sh && git add scripts/verify/checks.d"
  fi
  refuse "RUN-CHECKS: no check ran, so nothing was verified, at scripts/verify/checks.d. Fix: restore the checks with git checkout dev/build -- scripts/verify/checks.d && git add scripts/verify/checks.d"
fi
echo "run-checks: $ran checks passed ($mode on $what)"
