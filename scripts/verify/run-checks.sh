#!/bin/bash -p
# Runs every git-hook check in scripts/verify/checks.d, in name order. Contract: scripts/verify/checks.d/README
#   scripts/verify/run-checks.sh --staged             # pre-commit: the content of the index, which is what the commit will hold
#   scripts/verify/run-checks.sh --commit <rev>       # pre-push to dev/build, main, prod/build: the content of that commit, every check with --all
#   scripts/verify/run-checks.sh --range <base> <head> # pre-push of a lane: the content of <head>, each check limited to what differs from the tree of <base>
#   scripts/verify/run-checks.sh --commit-msg <file>  # commit-msg: the checks that read the message, on the content of the index
#   scripts/verify/run-checks.sh --all                # by hand and CI: the files on disk in this checkout
#   ... --only <id>[,<id>...]                          # after any mode but --commit-msg: only these checks (local-build, verify-arch)
#   ... --except <id>[,<id>...]                        # the same place: every check but these (the merge gate row, whose other rows run them)
#   ... --track <A|B>                                  # the same place: only the checks whose first 10 lines declare that track, or both
#                                                      #   (a check with no single valid "# run-checks: track <A|B|both>" line fails the run)
# All but --all write that content to a git worktree of its own (<git-dir>/parentodo-check-snapshot, kept between runs)
# and run the checks it holds there, so an unstaged edit or another checked-out branch cannot change the result.
# --range: every check still runs. A check gets --all on the pushed commit, exactly as with --commit, unless it
# declares "# run-checks: push-range" in its first 10 lines. Those checks run first, with --staged, in a tree that has
# HEAD at <base> and the content of <head> staged, so they see every difference between the two trees as one staged
# change and do only the work it can affect. <base> need not be an ancestor of <head>. A check may declare it only when its --staged finds everything its --all finds for
# such a change (scripts/verify/checks.d/README, "Slow checks"). A push-range check also runs --all on the pushed commit
# when the range changes its own file or a "# run-checks: runner <path>" file, and keeps its --staged run over the range:
# --all compares with HEAD^ only, so alone it can miss an earlier commit of the range (issue 124). A range that changes
# the check harness (isHarness in scripts/verify/lib/changed-paths.js) runs every check --all on the pushed commit instead, as --commit does.
# Known limits of --range, by design. The design and full merge gates close them: each runs a run-checks.sh row that
# runs every check the other rows of its tier do not (diff-risk.js GATES, pinned by hook-tiers.test.js), and a push of
# dev/build runs every check only after the landing. The limits:
# a push-range check sees only the inputs its --staged triggers, its runner list or the harness list name; a tool
# upgrade is in no key; check 43 under --commit compares with HEAD^ only. Symlinks are limited to two shapes by 14-symlinks.sh.
# A check that declares "# run-checks: tree" and that passed on the same input before prints
# "already passed on tree <12 hex>: <id>" and does not run (scripts/verify/check-stamps.js keeps the passes). The input
# is what the check was given: --all on a tree (--commit, the non-push-range checks of --range, a clean --all), or
# --staged on a tree over HEAD's tree (--staged, the push-range checks of --range). A --staged pass judges only a change,
# so it never stands for --all. --all counts as a tree only on a clean checkout (no change and no untracked file), as
# HEAD's tree, and then runs its tree checks without a pass on a snapshot of HEAD (--commit HEAD), so an ignored file of
# the checkout cannot make a pass. PARENTODO_GATE_NO_CACHE=1 runs every check and records nothing. MERGE_GATE=true,
# which gate-runner.js gives every merge gate row, reads no pass, since a pass is a ref its own user can write, and
# still records the passes of its tree checks.
# --staged during a merge of trusted dev/build (MERGE_HEAD is one commit on the first-parent line of refs/heads/dev/build,
# origin/dev/build or local/dev-build, so a tip it held, not a lane commit a landing reached) judges only what the merge
# adds beyond both parents: the base is the automatic merge of the two, with HEAD's side for each conflicted path, since
# what dev/build brought was judged where it landed. A pass then keys on that base tree, so it never stands for the same
# tree over HEAD. Any other merge is judged over HEAD.
# This scope does not see any rule break the automatic merge itself creates in lane-side files (a lane doc's cite of a
# line dev/build moved, a clean rename that makes a lane test skip), nor dev/build content a conflict resolution drops,
# and the trusted refs are writable by the local user. The push run (--range) and the merge gate judge the merged commit
# in full, so they are the backstop.
# PARENTODO_CHECKS_TIMING=1 prints "<check> <seconds>s" for every check that ran.
# A check with nothing staged to judge records one "skipped: <ID>: ..." line through select_staged
# (scripts/verify/lib/select.sh) in a folder of this run (PARENTODO_CHECK_SKIP_DIR, one file named PARENTODO_CHECK_NAME per
# check), and the summary line names those checks ("; 3 had nothing staged to judge: 10, 11, 12").
# Fails closed: a missing checks.d, a file in it that is not a check, a check that is not executable, any exit other
# than 0, and a run of zero checks all fail.
# run-checks: dynamic scripts/verify/lib/run-check.sh:23 "$check" -> scripts/verify/checks.d/*.sh
# run-checks: dynamic scripts/verify/check-stamps.js:89 command -> none
set -euo pipefail

# A hook names itself in PARENTODO_HOOK, and its run then ends with one line in <git-common-dir>/parentodo-hook-timing.log
# (scripts/verify/hook-timing.js reads it), or in the file PARENTODO_HOOK_TIMING_LOG names. Neither PARENTODO_HOOK nor
# PARENTODO_HOOK_WAIT reaches a check, so a run that a check starts logs nothing.
hook="${PARENTODO_HOOK:-}"
waited="${PARENTODO_HOOK_WAIT:-0}"
unset PARENTODO_HOOK PARENTODO_HOOK_WAIT
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time'; }
[ -z "$hook" ] || began_at="$(now)"
asked="${1:--}"
tree=""
ran=0
log_run() {
  local status=$? common
  [ -n "$hook" ] || return 0
  [[ "$waited" =~ ^[0-9]+(\.[0-9]+)?$ ]] || waited=0
  common="${PARENTODO_HOOK_TIMING_LOG:-}"
  [ -n "$common" ] || common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/parentodo-hook-timing.log" || return 0  # green-ok: the hook timing log only measures; a git call that cannot name the common dir skips that log and judges nothing
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$hook" "$(printf '%s' "${tree:--}" | cut -c1-12)" "$asked" "$ran" \
    "$(perl -e 'printf "%.2f", $ARGV[0] - $ARGV[1]' "$(now)" "$began_at")" "$waited" "$status" >>"$common" || true
}
trap 'log_run 2>/dev/null || true' EXIT

usage() {
  echo "usage: run-checks.sh --staged | --all | --commit <rev> | --range <base> <head> | --commit-msg <file>   [--only <id>[,<id>...]] [--except <id>[,<id>...]] [--track <A|B>] after any but --commit-msg" >&2
  exit 2
}
refuse() {
  printf '%s\n' "$1" >&2
  exit 1
}

only=""
except=""
track=""
while [ $# -ge 3 ] && [ "$1" != --commit-msg ]; do
  case "${*: -2:1}" in
    --only) only=",${*: -1}," ;;
    --except) except=",${*: -1}," ;;
    --track) track="${*: -1}" ;;
    *) break ;;
  esac
  set -- "${@:1:$(($# - 2))}"
done
case "$track" in ""|A|B) ;; *) usage ;; esac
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
caller_top="$(git rev-parse --show-toplevel 2>/dev/null || true)"  # green-ok: git failing reads as "another repo called", which unsets the variables below; the checks then read this repo
[ "$caller_top" = "$home" ] || unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
# A pathspec switch the caller exports changes what a check's own git pathspec matches: under GIT_LITERAL_PATHSPECS a
# "*.md" lists nothing, and the check passes with nothing judged.
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS
cd "$home"
[ "$mode" != --all ] || [ ! -f scripts/build/lib/gate-hold-check.sh ] || /bin/bash -p scripts/build/lib/gate-hold-check.sh || exit $?
# A red or stale nightly run is loud here too (never fails the run).
if [ "$mode" != --commit-msg ] && [ -f "$home/scripts/verify/nightly-status.sh" ]; then /bin/bash -p "$home/scripts/verify/nightly-status.sh" >&2 || true; fi  # green-ok: nightly-status.sh only prints the NIGHTLY-RED and NIGHTLY-STALE lines; it judges no check, and every check below still runs

root="$home"
what="the files on disk"
# The tree whose passes count (empty: none count), and HEAD's tree, which a --staged pass is judged against.
stamp_tree=""
stamp_base=""
clean_tree() {
  node "$home/scripts/verify/lib/tree-bytes.js" >/dev/null 2>&1 && git rev-parse --verify --quiet 'HEAD^{tree}'
}
[ "$mode" != --all ] || stamp_tree="$(clean_tree || true)"  # green-ok: a checkout that is not clean has no stamp tree, so no pass is read or recorded and every check runs
args=("$mode")
snapshot=""
scratch=""
kept=""
skips="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-skips.XXXXXX")"
cleanup() {
  rm -rf "$skips"
  [ -n "$scratch" ] || return 0
  [ -z "$snapshot" ] || [ "$snapshot" = "$kept" ] || git -C "$home" worktree remove --force "$snapshot" >/dev/null 2>&1 || { rm -rf "$snapshot"; git -C "$home" worktree prune >/dev/null 2>&1 || true; }
  rm -rf "$scratch"
}
trap 'log_run 2>/dev/null || true; cleanup' EXIT
scratch="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-checks.XXXXXX")"
scratch="$(cd "$scratch" && pwd -P)"
mkdir "$scratch/out"

# Prints the base commit of a --staged run during a merge of trusted dev/build (see the top of this file), or fails and
# the base stays HEAD. Both parents, so ancestry questions about HEAD hold for either side.
merge_scope() {
  local ours="$1" file other ref rc=0 tree path root
  file="$(git rev-parse --git-path MERGE_HEAD)" && [ -f "$file" ] || return 1
  other="$(cat "$file")" && [[ "$other" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] && git cat-file -e "$other^{commit}" 2>/dev/null || return 1
  # Trust a commit on dev/build's first-parent line, a tip it held; a lane commit is only reachable through a landing.
  for ref in refs/heads/dev/build refs/remotes/origin/dev/build refs/remotes/local/dev-build; do
    git show-ref --verify --quiet "$ref" && git rev-list --first-parent "$ref" >"$scratch/first-parent" 2>/dev/null &&
      grep -qxF -- "$other" "$scratch/first-parent" && break
    ref=""
  done
  [ -n "$ref" ] || return 1
  git merge-tree --write-tree -z --name-only --no-messages "$ours" "$other" >"$scratch/merge-tree" || rc=$?
  [ "$rc" -le 1 ] || return 1
  {
    IFS= read -r -d '' tree || return 1
    if [ "$rc" -eq 0 ]; then printf '%s\n' "$tree"; else
      GIT_INDEX_FILE="$scratch/merge-index" git read-tree "$tree" || return 1
      while IFS= read -r -d '' path; do
        # A file/directory conflict moves HEAD's file to "<path>~<ours>" and leaves dev/build's directory there; restore
        # HEAD's file at that root and clear the directory, so the base is HEAD's side and the resolution is judged.
        root="${path%"~$ours"}"
        GIT_INDEX_FILE="$scratch/merge-index" git --literal-pathspecs ls-files -z -- "$path" "$root" |
          GIT_INDEX_FILE="$scratch/merge-index" git update-index -z --force-remove --stdin || return 1
        git --literal-pathspecs ls-tree -r -z "$ours" -- "$root" | GIT_INDEX_FILE="$scratch/merge-index" git update-index -z --index-info || return 1
      done
      GIT_INDEX_FILE="$scratch/merge-index" git write-tree
    fi
  } <"$scratch/merge-tree" >"$scratch/merge-base-tree" || return 1
  GIT_AUTHOR_NAME=run-checks GIT_AUTHOR_EMAIL=run-checks@localhost GIT_COMMITTER_NAME=run-checks GIT_COMMITTER_EMAIL=run-checks@localhost \
    git commit-tree "$(cat "$scratch/merge-base-tree")" -p "$ours" -p "$other" -m "merge base" </dev/null
}

if [ "$mode" != --all ]; then
  if [ "$mode" = --commit ]; then
    head="$(git rev-parse --verify --quiet "$2^{commit}")" || refuse "RUN-CHECKS: $2 is not a commit in this clone, so its content cannot be checked, at scripts/verify/run-checks.sh:1. Fix: git fetch, then run the same git command again."
    tree="$(git rev-parse "$head^{tree}")"
    stamp_tree="$tree"
    what="commit ${head:0:12}"
    args=(--all)
  elif [ "$mode" = --range ]; then
    # The snapshot's HEAD ($head) is the base here, and the pushed commit gives the content.
    pushed="$(git rev-parse --verify --quiet "$3^{commit}")" || refuse "RUN-CHECKS: $3 is not a commit in this clone, so its content cannot be checked, at scripts/verify/run-checks.sh:1. Fix: git fetch, then run the same git command again."
    head="$(git rev-parse --verify --quiet "$2^{commit}")" || refuse "RUN-CHECKS: the base $2 is not a commit in this clone, so the pushed range cannot be read, at scripts/verify/run-checks.sh:1. Fix: git fetch, then run the same git command again."
    tree="$(git rev-parse "$pushed^{tree}")"
    stamp_tree="$tree"
    stamp_base="$(git rev-parse "$head^{tree}")"
    what="range ${head:0:12}..${pushed:0:12}"
    args=(--staged)
    # A range that changes the check harness (isHarness in scripts/verify/lib/changed-paths.js) is judged by the checks
    # it changes, so every check runs --all on the pushed commit, as with --commit (review r6 of hooks-targeted).
    list_refusal="RUN-CHECKS: the files the range ${head:0:12}..${pushed:0:12} changes could not be listed (the line above says why), at scripts/verify/lib/changed-paths.js:1. Fix: restore it with git checkout dev/build -- scripts/verify/lib/changed-paths.js, then run the same git command again."
    harness="$(node "$home/scripts/verify/lib/changed-paths.js" --from "$head" --to "$pushed" --harness)" || refuse "$list_refusal"
    node "$home/scripts/verify/lib/changed-paths.js" --from "$head" --to "$pushed" >"$scratch/changed" || refuse "$list_refusal"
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
    head="$(git rev-parse --verify --quiet 'HEAD^{commit}' || true)"  # green-ok: no readable HEAD means the empty base below, against which every staged file is new, so the checks judge more, not less
    what="the staged content"
    if [ "$mode" = --staged ] && [ -n "$head" ] && merged="$(merge_scope "$head")"; then
      head="$merged"
      what="the staged content beyond its merge of dev/build"
    fi
    # A repo with no commit yet: every staged file is new, so the base is an empty commit.
    [ -n "$head" ] || head="$(GIT_AUTHOR_NAME=run-checks GIT_AUTHOR_EMAIL=run-checks@localhost GIT_COMMITTER_NAME=run-checks GIT_COMMITTER_EMAIL=run-checks@localhost \
      git commit-tree "$(git mktree </dev/null)" -m "empty base" </dev/null)"
    if [ "$mode" = --commit-msg ]; then
      args=(--commit-msg "$message")
    else
      stamp_tree="$tree"
      stamp_base="$(git rev-parse "$head^{tree}")"
    fi
  fi
  # From here every git command is about the snapshot or about the repo as a whole, never the hook's index.
  unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
  # One tree per worktree stays between runs, in the worktree's own git folder, and each run brings it to the content
  # under check, which writes only the files that differ. It is filled from the tree object, never from the files the
  # user edits. One run at a time holds it (descriptor 9, closed for the checks); a second run in the worktree, a
  # machine with no lockf or flock, and a tree that git cannot bring to the content all get a temporary copy.
  kept="$(cd "$(git rev-parse --absolute-git-dir)" && pwd -P)/parentodo-check-snapshot"
  # HEAD at $head, the index and the files at $tree, and no other file: a check may leave a file, a link or an edit.
  fill() {
    local dirt
    [ "$(git -C "$kept" rev-parse --show-toplevel 2>/dev/null)" = "$kept" ] || return 1
    git -C "$kept" update-ref --no-deref HEAD "$head" && git -C "$kept" read-tree --reset -u "$tree" && git -C "$kept" clean -ffdxq || return 1
    dirt="$(git -C "$kept" status --porcelain --untracked-files=all --ignored)" || return 1
    [ -z "$dirt" ] || ! grep -qv '^[MADRCT]  ' <<<"$dirt"
  }
  keep() {
    { : >>"$kept.lock"; } 2>/dev/null || return 1
    exec 9>>"$kept.lock"
    if command -v lockf >/dev/null 2>&1; then lockf -s -t 0 9 || return $?
    elif command -v flock >/dev/null 2>&1; then flock -n 9 || return 75
    else return 1; fi
    if fill >/dev/null 2>&1; then return 0; fi
    git worktree remove --force "$kept" >/dev/null 2>&1 || true
    rm -rf "$kept"
    # --force takes the path over from a registration whose folder is gone. Never "git worktree prune": that drops
    # every worktree whose folder is missing, such as a lane on a volume that is not mounted.
    git worktree add --force --quiet --detach --no-checkout "$kept" "$head" >&2 && fill
  }
  # The merge gate checks a new tree every time: a tool may keep results by file path and time (SwiftLint does), and
  # the kept tree has the same paths in every run.
  busy=gate
  if [ "${MERGE_GATE:-false}" != true ]; then
    busy=0
    keep || busy=$?
  fi
  if [ "$busy" = 0 ]; then
    snapshot="$kept"
  else
    exec 9>&-
    # 75: lockf could not take the lock at once.
    case "$busy" in
      gate) ;;
      75) echo "run-checks: the kept snapshot of this worktree is in use by another run, so this run checks a temporary copy." >&2 ;;
      *) echo "run-checks: the kept snapshot of this worktree is not usable (no lockf or flock, or git could not fill it; the lines above say why), so this run checks a temporary copy." >&2 ;;
    esac
    snapshot="$scratch/tree"
    git worktree add --quiet --detach --no-checkout "$snapshot" "$head" >&2
    git -C "$snapshot" read-tree "$tree"
    git -C "$snapshot" checkout-index --all --index
  fi
  # A filter, ident, eol or encoding attribute in the shared git config rewrites what checkout-index writes.
  rewritten="$(node "$home/scripts/verify/lib/tree-bytes.js" --bytes-only "$snapshot" 2>&1)" ||
    refuse "RUN-CHECKS: the checkout of $what is not shown to hold its committed bytes, so no check may run on it: ${rewritten%%$'\n'*}, at scripts/verify/run-checks.sh:1. Fix: for a file named there, find what rewrites it with git check-attr --all -- <file> and git config --show-origin --get-regexp '^filter[.]' and remove that attribute or filter driver; for a node or git error, restore the helper with git checkout dev/build -- scripts/verify/lib/tree-bytes.js. Then run the same git command again."
  root="$snapshot"
fi

dir="$root/scripts/verify/checks.d"
if [ ! -d "$dir" ]; then
  if [ -n "$snapshot" ]; then
    refuse "RUN-CHECKS: $what has no scripts/verify/checks.d folder, so nothing can be verified, at scripts/verify/checks.d. Fix: bring the checks in with git merge dev/build (a branch older than the checks), or restore them with git checkout dev/build -- scripts/verify/checks.d && git add scripts/verify/checks.d"
  fi
  refuse "RUN-CHECKS: this checkout has no scripts/verify/checks.d folder, so nothing can be verified, at scripts/verify/checks.d. Fix: git checkout -- scripts/verify/checks.d"
fi

# The checks the commit hook leaves to pre-push: "<check-id><TAB><reason>" lines of check-tiers.txt in the tree under check.
# A check that is not listed runs at commit, so a new check and a tree without the file lose nothing.
tiers="scripts/verify/check-tiers.txt"
push_tier=","
tier_line=$'^([0-9][0-9]-[a-z0-9-]+)\t[^[:space:]]'
if [ -f "$root/$tiers" ]; then
  n=0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$line" in ""|"#"*) continue ;; esac
    [[ "$line" =~ $tier_line ]] || refuse "RUN-CHECKS: a line of check-tiers.txt is not \"<check-id><TAB><reason>\", so the tier of its check cannot be read, at $tiers:$n. Fix: write the id of a check in scripts/verify/checks.d, one tab, then why pre-push runs it and the commit hook does not; start a comment with #."
    id="${BASH_REMATCH[1]}"
    [ -f "$dir/$id.sh" ] || refuse "RUN-CHECKS: check-tiers.txt names $id, but $what has no scripts/verify/checks.d/$id.sh, so the list is stale, at $tiers:$n. Fix: delete that line, or name a check that exists (ls scripts/verify/checks.d)."
    push_tier+="$id,"
  done <"$root/$tiers"
fi
for id in ${only//,/ }; do
  [ -f "$dir/$id.sh" ] || refuse "RUN-CHECKS: --only names $id, but $what has no scripts/verify/checks.d/$id.sh, so it would never run, at scripts/verify/checks.d. Fix: name a check that exists (ls scripts/verify/checks.d), or bring it in with git merge dev/build."
done
for id in ${except//,/ }; do
  [ -f "$dir/$id.sh" ] || refuse "RUN-CHECKS: --except names $id, but $what has no scripts/verify/checks.d/$id.sh, so the list is stale and another check may be the one meant, at scripts/verify/checks.d. Fix: name a check that exists (ls scripts/verify/checks.d), or drop $id from --except."
done
wanted() { { [ -z "$only" ] || [[ "$only" == *",$1,"* ]]; } && [[ "$except" != *",$1,"* ]]; }
declares() { grep -qx "# run-checks: $2" <<<"$(sed -n '1,10p' "$1")"; }
# --track reads every check's declared track before --only and --except narrow the list further; a check that lost its
# line cannot hide from the selection (scripts/verify/lib/track-select.sh).
[ -z "$track" ] || . "$home/scripts/verify/lib/track-select.sh"
# grep exits 1 for no match and above 1 on an error; an error counts as a hit, so an unreadable runner list never leaves
# a check on --staged. The match ignores case, on the safe side: a case variant upgrades its check, which runs more (issue 124).
all_on_pushed=","
if [ "$mode" = --range ]; then
  for check in "$dir"/[0-9][0-9]-*.sh; do
    declares "$check" push-range || continue  # green-ok: a check whose declaration cannot be read is no push-range check, so it runs --all on the pushed commit, which judges more
    id="$(basename "$check" .sh)"
    [ -z "$only" ] || [[ "$only" == *",$id,"* ]] || continue
    rc=0
    hit="$(grep -m 1 -iFxf <(printf '%s\n' "scripts/verify/checks.d/$id.sh"; sed -n '1,10s/^# run-checks: runner //p' "$check") "$scratch/changed")" || rc=$?
    case "$rc" in 0|1) ;; *) hit="its runner list" ;; esac
    [ -n "$hit" ] || continue
    printf 'run-checks: %s changes how %s runs (it is on its runner list), so %s runs --staged over the range and --all on the pushed commit.\n' "$hit" "$id" "$id" >&2
    all_on_pushed+="$id,"
  done
fi

# Lines "<slot> hit <id>" (a recorded pass) and "<slot> tree <id>" (a tree check without one), where slot is "all" or
# "staged". node missing or failing leaves them out, and every check runs.
stamps=""
[ "${PARENTODO_GATE_NO_CACHE:-}" != 1 ] || stamp_tree=""
lookup() {
  local slot="$1" base="$2" out kind id
  shift 2
  [ -n "$stamp_tree" ] && [ $# -gt 0 ] || return 0
  out="$(node "$home/scripts/verify/check-stamps.js" lookup "$root" "$slot" "$stamp_tree" "$base" "$@" 2>/dev/null)" || return 0  # green-ok: no pass read means every check runs
  while read -r kind id; do
    [ -n "$id" ] || continue
    [ "$kind" != hit ] || [ "${MERGE_GATE:-false}" != true ] || kind=tree
    stamps+="$slot $kind $id"$'\n'
  done <<<"$out"
}
# The slot of a check's pass: what the check is given, --staged (over $stamp_base) or --all.
slot_of() {
  if [ "$mode" = --staged ] || { [ "$mode" = --range ] && declares "$1" push-range && [[ "$all_on_pushed" != *",$(basename "$1" .sh),"* ]]; }; then echo staged; else echo all; fi
}
all_ids=()
staged_ids=()
if [ -n "$stamp_tree" ] && [ "$mode" != --commit-msg ]; then
  for check in "$dir"/[0-9][0-9]-*.sh; do
    id="$(basename "$check" .sh)"
    if [ -n "$track" ] && [[ "$tracked" != *",$id,"* ]]; then continue; fi
    if [ "$(slot_of "$check")" = staged ]; then staged_ids+=("$id"); else all_ids+=("$id"); fi
  done
fi
lookup all - ${all_ids[@]+"${all_ids[@]}"}
lookup staged "$stamp_base" ${staged_ids[@]+"${staged_ids[@]}"}
has_stamp() { [[ $'\n'"$stamps" == *$'\n'"$1"$'\n'* ]]; }
passed_all=()
passed_staged=()

hits=0
skipped=()
failed=""
# --all: the tree checks without a pass, which run on the snapshot below and not on the files on disk.
fresh=()
if [ "$mode" = --all ] && [ -n "$stamp_tree" ]; then
  while read -r slot kind id; do
    if [ "$kind" = tree ] && wanted "$id"; then
      if [ -z "$track" ]; then fresh+=("$id")
      elif [[ "$tracked" == *",$id,"* ]]; then fresh+=("$id")
      fi
    fi
  done <<<"$stamps"
fi
delegated=",$(IFS=,; printf '%s' "${fresh[*]-}"),"
if [ ${#fresh[@]} -gt 0 ]; then
  ran=$((ran + ${#fresh[@]}))
  delegated_args=(--commit HEAD --only "${delegated:1:${#delegated}-2}")
  [ -z "$track" ] || delegated_args+=(--track "$track")
  if ! "$home/scripts/verify/run-checks.sh" "${delegated_args[@]}"; then failed="$failed (the tree checks on HEAD above)"; fi
fi
jobs="${PARENTODO_CHECK_JOBS:-}"
if [[ ! "$jobs" =~ ^[1-9][0-9]*$ ]]; then
  cores=2
  if ! cores="$(sysctl -n hw.logicalcpu 2>/dev/null)"; then
    if ! cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"; then cores=2; fi
  fi
  jobs=$(( cores / 2 ))
fi
[ "$jobs" -ge 1 ] || jobs=1
# run_check lives in scripts/verify/lib/run-check.sh (rule scripts-sh budget); it reads the globals of this script.
. "$home/scripts/verify/lib/run-check.sh"
# Runs the checks of $batch ("<slot> <path>" each) with the given arguments. The checks the commit hook leaves to
# pre-push ($push_tier) build, install, link node_modules into the tree or run tests, so each of them runs alone, after
# the others, which only read the tree and run up to $jobs at once. Reports come in name order as far as they are ready.
batch=()
run_batch() {
  local entry started=0
  [ ${#batch[@]} -gt 0 ] || return 0
  for entry in "${batch[@]}"; do
    [[ "$push_tier" != *",$(basename "${entry#* }" .sh),"* ]] || continue
    run_check start "${entry%% *}" "${entry#* }" "$@" &
    started=$((started + 1))
    [ $((started % jobs)) -ne 0 ] || wait
  done
  wait
  for entry in "${batch[@]}"; do
    [[ "$push_tier" != *",$(basename "${entry#* }" .sh),"* ]] || run_check start "${entry%% *}" "${entry#* }" "$@"
    run_check report "${entry%% *}" "${entry#* }" "$@"
  done
  batch=()
}
later=()
left=()
shopt -s nullglob dotglob
for check in "$dir"/*; do
  name="${check##*/}"
  [ "$name" != README ] || continue
  wanted "${name%.sh}" || continue  # green-ok: wanted is the --only/--except predicate itself; a check it leaves out was asked not to run, and it cannot fail on an error
  if [ -n "$track" ] && [[ "$tracked" != *",${name%.sh},"* ]]; then
    continue
  fi
  [[ "$delegated" != *",${name%.sh},"* ]] || continue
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
  if { [ "$mode" = --staged ] || [ "$mode" = --commit-msg ]; } && [ -z "$only" ] && [[ "$push_tier" == *",${name%.sh},"* ]]; then
    left+=("${name%.sh}")
    continue
  fi
  # An upgraded push-range check keeps its --staged run over the range; the all-slot branch below still queues --all.
  if [ "$mode" = --range ] && [[ "$all_on_pushed" == *",${name%.sh},"* ]]; then batch+=("staged $check"); fi
  if [ "$mode" = --range ] && [ "$(slot_of "$check")" = all ]; then
    later+=("all $check")
    continue
  fi
  batch+=("$(slot_of "$check") $check")
done
run_batch "${args[@]}"
if [ "${#later[@]}" -gt 0 ]; then
  # The same tree as --commit: HEAD is the pushed commit and nothing is staged.
  git -C "$snapshot" reset --quiet --soft "$pushed"
  batch=("${later[@]}")
  run_batch --all
fi

# Only a snapshot records a pass: --all hands its tree checks to one, so nothing is kept there.
record() {
  local slot="$1" base="$2"
  shift 2
  [ $# -gt 0 ] || return 0
  node "$home/scripts/verify/check-stamps.js" record "$root" "$slot" "$stamp_tree" "$base" "$@" >/dev/null 2>&1 || true  # green-ok: a pass that is not recorded only means the check runs again
}
record all - ${passed_all[@]+"${passed_all[@]}"}
record staged "$stamp_base" ${passed_staged[@]+"${passed_staged[@]}"}

[ "$mode" != --staged ] || [ ${#left[@]} -eq 0 ] || echo "run-checks: pre-push runs $(IFS=,; printf '%s' "${left[*]}" | sed 's/,/, /g') ($tiers)"
if [ -n "$failed" ]; then
  echo "run-checks: FAILED$failed ($ran checks ran, $mode on $what). Nothing was committed or pushed. Apply each Fix above and run the same git command again." >&2
  exit 1
fi
if [ $((ran + hits)) -eq 0 ]; then
  if [ "$mode" = --commit-msg ]; then
    refuse "RUN-CHECKS: no check read the commit message, so nothing was verified, at scripts/verify/checks.d. Fix: restore the message checks with git checkout dev/build -- scripts/verify/checks.d/80-commit-subject.sh && git add scripts/verify/checks.d"
  fi
  refuse "RUN-CHECKS: no check ran, so nothing was verified, at scripts/verify/checks.d. Fix: restore the checks with git checkout dev/build -- scripts/verify/checks.d && git add scripts/verify/checks.d"
fi
nothing=""
[ ${#skipped[@]} -eq 0 ] || nothing="; ${#skipped[@]} had nothing staged to judge: $(IFS=,; printf '%s' "${skipped[*]}" | sed 's/,/, /g')"
if [ "$hits" -gt 0 ]; then
  echo "run-checks: $ran checks passed and $hits had already passed on tree ${stamp_tree:0:12} ($mode on $what)$nothing"
else
  echo "run-checks: $ran checks passed ($mode on $what)$nothing"
fi

# run-checks: dynamic scripts/verify/run-checks.sh:119 /bin/bash -> scripts/build/lib/gate-hold-check.sh
# run-checks: dynamic scripts/verify/run-checks.sh:121 /bin/bash -> scripts/verify/nightly-status.sh
