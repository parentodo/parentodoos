#!/usr/bin/env bash
# Runs every git-hook check in scripts/verify/checks.d, in name order. Contract: scripts/verify/checks.d/README
#   scripts/verify/run-checks.sh --staged             # pre-commit: the content of the index, which is what the commit will hold
#   scripts/verify/run-checks.sh --commit <rev>       # pre-push to dev/build, main, prod/build: the content of that commit, every check with --all
#   scripts/verify/run-checks.sh --range <base> <head> # pre-push of a lane: the content of <head>, each check limited to what differs from the tree of <base>
#   scripts/verify/run-checks.sh --commit-msg <file>  # commit-msg: the checks that read the message, on the content of the index
#   scripts/verify/run-checks.sh --all                # by hand and CI: the files on disk in this checkout
# All but --all write that content to a temporary git worktree and run the checks it holds there, so an unstaged
# edit or another checked-out branch cannot change the result.
# --range: every check still runs. A check gets --all on the pushed commit, exactly as with --commit, unless it
# declares "# run-checks: push-range" in its first 10 lines. Those checks run first, with --staged, in a tree that has
# HEAD at <base> and the content of <head> staged, so they see every difference between the two trees as one staged
# change and do only the work it can affect. <base> need not be an ancestor of <head>. A check may declare it only when its --staged finds everything its --all finds for
# such a change (scripts/verify/checks.d/README, "Slow checks"). A range that changes the check harness (isHarness in
# scripts/verify/lib/changed-paths.js) runs every check --all on the pushed commit instead, as --commit does.
# Known limits of --range, by design (the merge gate runs every check on the exact head, so none reaches dev/build):
# a push-range check sees only the inputs its --staged triggers or the harness list name; a tool upgrade is in no key;
# check 43 under --commit compares with HEAD^ only. Symlinks are limited to two shapes by 14-symlinks.sh.
# PARENTODO_CHECKS_TIMING=1 prints "<check> <seconds>s" for every check that ran.
# Fails closed: a missing checks.d, a file in it that is not a check, a check that is not executable, any exit other
# than 0, and a run of zero checks all fail.
set -euo pipefail

usage() {
  echo "usage: run-checks.sh --staged | --all | --commit <rev> | --range <base> <head> | --commit-msg <file>" >&2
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
  --range) { [ $# -eq 3 ] && [ -n "$2" ] && [ -n "$3" ]; } || usage ;;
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
  elif [ "$mode" = --range ]; then
    # The snapshot's HEAD ($head) is the base here, and the pushed commit gives the content.
    pushed="$(git rev-parse --verify --quiet "$3^{commit}")" || refuse "RUN-CHECKS: $3 is not a commit in this clone, so its content cannot be checked, at scripts/verify/run-checks.sh:1. Fix: git fetch, then run the same git command again."
    head="$(git rev-parse --verify --quiet "$2^{commit}")" || refuse "RUN-CHECKS: the base $2 is not a commit in this clone, so the pushed range cannot be read, at scripts/verify/run-checks.sh:1. Fix: git fetch, then run the same git command again."
    tree="$pushed^{tree}"
    what="range ${head:0:12}..${pushed:0:12}"
    args=(--staged)
    # A range that changes the check harness (isHarness in scripts/verify/lib/changed-paths.js) is judged by the checks
    # it changes, so every check runs --all on the pushed commit, as with --commit (review r6 of hooks-targeted).
    harness="$(node "$home/scripts/verify/lib/changed-paths.js" --from "$head" --to "$pushed" --harness)" ||
      refuse "RUN-CHECKS: the files the range ${head:0:12}..${pushed:0:12} changes could not be listed (the line above says why), at scripts/verify/lib/changed-paths.js:1. Fix: restore it with git checkout dev/build -- scripts/verify/lib/changed-paths.js, then run the same git command again."
    if [ -n "$harness" ]; then
      printf 'run-checks: %s is part of the check harness, so every check runs --all on the pushed commit.\n' "${harness%%$'\n'*}" >&2
      mode=--commit
      head="$pushed"
      what="commit ${pushed:0:12}"
      args=(--all)
    fi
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
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time'; }
# Runs one check with the given arguments and records a failure.
run_check() {
  local check="$1" name="${1##*/}" status=0 output began=""
  shift
  ran=$((ran + 1))
  [ "${PARENTODO_CHECKS_TIMING:-}" != 1 ] || began="$(now)"
  # Descriptor 3 is the terminal: a check writes a progress line there before slow work.
  output="$(cd "$root" && PARENTODO_CHECK_ROOT="$root" "$check" "$@" 3>&2 2>&1)" || status=$?
  [ -z "$began" ] || printf '%s %ss\n' "$name" "$(perl -e 'printf "%.2f", $ARGV[0] - $ARGV[1]' "$(now)" "$began")" >&2
  [ "$status" -ne 0 ] || return 0
  # Messages name files from the top of the repo, never the temporary folder.
  # macOS prints /var for the folder /private/var, so strip both forms.
  local strip="$snapshot/" bare="${snapshot#/private}/"
  [ -z "$snapshot" ] || output="${output//$strip/}"
  [ -z "$snapshot" ] || output="${output//$bare/}"
  [ -z "$output" ] || printf '%s\n' "$output" >&2
  case "$status" in
    1) [ -n "$output" ] || printf 'RUN-CHECKS: %s failed and printed no reason, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and make the check print what is wrong and how to fix it.\n' "$name" "$name" "$name" "$1" >&2 ;;
    126|127) printf 'RUN-CHECKS: %s needs a command that is not installed on this machine (the line above names it), at scripts/verify/checks.d/%s:1. Fix: install that command (for example brew install node, or run: make setup INSTALL=1), then run the same git command again.\n' "$name" "$name" >&2 ;;
    *) printf 'RUN-CHECKS: %s ended with exit %s, which is a broken check and not a finding, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and repair the check.\n' "$name" "$status" "$name" "$name" "$1" >&2 ;;
  esac
  failed="$failed $name"
}
declares() { sed -n '1,10p' "$1" | grep -qx "# run-checks: $2"; }

later=()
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
  if [ "$mode" = --commit-msg ] && ! declares "$check" commit-msg; then
    continue
  fi
  if [ "$mode" = --range ] && ! declares "$check" push-range; then
    later+=("$check")
    continue
  fi
  run_check "$check" "${args[@]}"
done
if [ "${#later[@]}" -gt 0 ]; then
  # The same tree as --commit: HEAD is the pushed commit and nothing is staged.
  git -C "$snapshot" reset --quiet --soft "$pushed"
  for check in "${later[@]}"; do run_check "$check" --all; done
fi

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
