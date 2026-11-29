#!/usr/bin/env bash
# Sourced by review-receipt.sh: which shape a two-parent merge has, and the content rule of a pull.

# The merge direction that needs a receipt of its own: the integration line takes a lane. Range mode passes the range
# start as RANGE_BASE: every merge of a train has it in its first parent, a lane that merged dev/build into itself (even
# with -s ours) only in its merged parent. Otherwise the line is local dev/build (everything, with no dev/build).
RANGE_BASE=""
CLEAN_MERGE_ERROR=""
on_integration_line() {
  if [ -n "$RANGE_BASE" ]; then is_ancestor "$RANGE_BASE" "$1"; return; fi
  local integ; integ="$(git rev-parse --verify --quiet dev/build 2>/dev/null || true)"
  [ -z "$integ" ] || is_ancestor "$1" "$integ"
}

# The shapes of a two-parent merge, each with its verdict in verify_with:
#   line  the line took a lane: no own content, and a receipt of the merged parent covers the merge.
#   pull  range mode, the range start is not in the first parent, and the merged parent is the tip of
#         refs/remotes/origin/dev/build (by that full name only): a non-fast-forward pull of origin, such as a Docs Bot
#         commit. The line rule, and the merge is git's clean merge of its parents (is_clean_merge).
#   lane  anything else, such as a lane that merged dev/build into itself: only a receipt of the merge itself covers it.
merge_shape() { # <first parent> <merged parent>
  local origin_tip
  if on_integration_line "$1"; then echo line; return; fi
  origin_tip="$(git show-ref --verify --hash refs/remotes/origin/dev/build 2>/dev/null || true)"
  if [ -n "$RANGE_BASE" ] && [ "$2" = "$origin_tip" ]; then echo pull; else echo lane; fi
}

# -s ours, or the local copy of a file origin changed, shows no --cc content of its own but reverts origin's change,
# so a pull has to be exactly the tree git's own merge makes from one merge base. A conflict resolved by hand fails too.
# The merge runs in a scratch repo over this one's objects and shallow boundary: a merge driver, merge.default, GIT_ATTR_SOURCE or
# .git/info/attributes (which no flag switches off in place) would make git's merge here agree with a pull that drops a side.
is_clean_merge() { # <merge> <first parent> <merged parent>; CLEAN_MERGE_ERROR says why git's merge could not run
  local objects shallow tree status=0
  CLEAN_MERGE_ERROR=""
  [ "$(git merge-base --all "$2" "$3" | wc -l | tr -d ' ')" = 1 ] || return 1
  objects="$(git rev-parse --path-format=absolute --git-path objects)" \
    && shallow="$(git rev-parse --path-format=absolute --git-path shallow)" || { CLEAN_MERGE_ERROR="git rev-parse --git-path failed"; return 1; }
  # shellcheck disable=SC2046
  tree="$(unset GIT_ATTR_SOURCE $(git rev-parse --local-env-vars)
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1
    trap 'rm -rf "${scratch:-}"' EXIT
    made="$(mktemp -d 2>&1)" || { printf 'mktemp -d: %s' "$made"; exit 2; }
    scratch="$made"
    err="$(git init -q --bare --template= "$scratch" 2>&1 && printf '%s\n' "$objects" 2>&1 >"$scratch/objects/info/alternates" \
      && { [ ! -f "$shallow" ] || cp "$shallow" "$scratch/shallow" 2>&1; })" || { printf 'a scratch repo in %s: %s' "$scratch" "$err"; exit 2; }
    GIT_DIR="$scratch" git -c core.attributesFile=/dev/null merge-tree --write-tree "$2" "$3" 2>"$scratch/stderr" \
      || { status=$?; [ "$status" = 1 ] || printf 'git merge-tree: %s' "$(cat <"$scratch/stderr")"; exit "$status"; })" || status=$?
  case "$status" in
    0) [ "$tree" = "$(git rev-parse "$1^{tree}")" ] ;;
    1) return 1 ;;
    *) CLEAN_MERGE_ERROR="${tree:-exit $status}"; return 1 ;;
  esac
}

clean_merge_message() {
  if [ -n "$CLEAN_MERGE_ERROR" ]; then
    printf "could not run git's merge to check the pull %s, so the check refuses it without a verdict on the merge: %s\nfree the temp dir or fix git, then run the check again" "$1" "$CLEAN_MERGE_ERROR"
    return
  fi
  printf "a pull of origin/dev/build must be git's clean merge of its two parents with no local merge config, but %s is not (it drops or changes a side, or resolves a conflict)\nredo the pull with git merge origin/dev/build, or rebase the local commits onto origin/dev/build" "$1"
}
