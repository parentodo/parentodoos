#!/usr/bin/env bash
# Sourced by review-receipt.sh: the direct-exempt command. Uses fail, resolve_commit, self_eligible and PROG from the caller.

# The written rule asks receipts of merges and of Docs Bot commits pulled from origin. A commit made directly on the
# integration line that only touches what a self receipt may cover (self_eligible on parent..commit) needs none, as
# the pre-commit hook lets it land; a Docs Bot commit still needs the puller's self receipt, and code needs a review.
DOCS_BOT_EMAIL=bot@parentodo.local
cmd_direct_exempt() {
  [ $# -eq 1 ] || fail "direct-exempt needs <rev> or --staged"
  local rev_sha parents author
  if [ "$1" = "--staged" ]; then
    local head_sha tree staged
    head_sha="$(resolve_commit HEAD)"
    tree="$(git write-tree)" || fail "cannot write the index tree to check the staged change"
    staged="$(GIT_AUTHOR_NAME=review-receipt GIT_AUTHOR_EMAIL=review-receipt@localhost \
      GIT_COMMITTER_NAME=review-receipt GIT_COMMITTER_EMAIL=review-receipt@localhost \
      git commit-tree "$tree" -p "$head_sha" -m staged)" || fail "cannot build a commit from the staged change"
    self_eligible "$head_sha" "$staged" || fail "${SELF_REASON//"$head_sha..$staged"/the staged change}"
    printf '%s: the staged change only touches docs or tests and needs no receipt\n' "$PROG"
    return 0
  fi
  rev_sha="$(resolve_commit "$1")"
  read -r -a parents <<<"$(git rev-list --parents -n 1 "$rev_sha")"
  [ "${#parents[@]}" -eq 2 ] || fail "${rev_sha:0:12} is not a commit with one parent, so it is no direct commit"
  author="$(git log -1 --format='%an <%ae>' "$rev_sha")"
  case "$author" in
    *"Docs Bot"*|*"<$DOCS_BOT_EMAIL>") fail "${rev_sha:0:12} is a Docs Bot commit ($author); the puller's self receipt has to cover it" ;;
  esac
  # Name the commit, not parent..commit: the parent is another landing a range report must not seem to blame.
  self_eligible "${parents[1]}" "$rev_sha" || fail "${SELF_REASON//"${parents[1]}..$rev_sha"/${rev_sha:0:12}}"
  printf '%s: direct commit %s only touches docs or tests and needs no receipt\n' "$PROG" "${rev_sha:0:12}"
}
