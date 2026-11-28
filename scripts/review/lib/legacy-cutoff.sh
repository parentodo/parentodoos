#!/usr/bin/env bash
# Sourced by review-receipt.sh: LEGACY_BEFORE, the last dev/build commit before the report copies landed. A receipt
# with no reportSha256 keeps reading its report paths only when its head is in the history of that commit. Uses fail
# and is_ancestor from the caller.
#
# The cutoff is computed, never written down: the landing is the oldest commit on the first-parent line of
# refs/heads/dev/build that adds COPIES_MARKER, and LEGACY_BEFORE is its first parent. With the marker landed by a
# --no-ff merge on a first-parent line that only grows (the train shape), whatever landed before it is legacy and
# nothing after it is, wherever a lane branched. Until the marker is on that line, every commit of dev/build is legacy
# and no lane commit is. The line read is the verifying clone's dev/build, never the head
# under review: a lane that deletes or moves the marker in its own tree changes nothing here.
# A fast-forward of dev/build onto a lane that merged dev/build puts that lane's merge first on the line. Its merged
# parent then already holds a landing, which is a merge too, so the walk follows merged parents down to the merge whose
# merged side added the marker in a plain commit. Any shape the walk cannot read (no dev/build branch, an octopus, a
# git failure, too many steps) leaves nothing legacy.
# Two shapes the graph cannot tell from a normal line are open (pre-review attack r6 F2, F3). The marker added by a
# plain commit on dev/build, then a fast-forward onto a lane that branched before it: that lane's head becomes the
# cutoff. A train branch merged into a dev/build that moved after the train started: the walk takes the train's commit
# before the landing, and the landings dev/build took meanwhile lose legacy (rerecord-copies.sh records them again).
COPIES_MARKER=scripts/review/lib/report-store.sh
CUTOFF_STEPS=16

# Set by legacy_cutoff, once per run, and never read from the environment.
CUTOFF_STATE=""
LEGACY_BEFORE_SHA=""
COPIES_LANDING=""

# The oldest commit on the first-parent line of $1 that changes the marker against its first parent: the one that adds it.
marker_added_on() {
  local walk
  walk="$(git rev-list --first-parent "$1" -- "$COPIES_MARKER")" || return 1
  printf '%s\n' "${walk##*$'\n'}"
}

legacy_cutoff() {
  [ -z "$CUTOFF_STATE" ] || return 0
  local tip landing inner line first="" steps=0
  tip="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}')" || { CUTOFF_STATE=no-branch; return 0; }
  CUTOFF_STATE=unreadable
  landing="$(marker_added_on "$tip")" || return 0
  if [ -z "$landing" ]; then
    CUTOFF_STATE=not-landed
    LEGACY_BEFORE_SHA="$tip"
    return 0
  fi
  while :; do
    steps=$((steps + 1))
    [ "$steps" -le "$CUTOFF_STEPS" ] || return 0
    line="$(git rev-list --parents -n 1 "$landing")" || return 0
    # shellcheck disable=SC2086
    set -- $line
    first="${2:-}"
    case $# in
      1|2) break ;;
      3) ;;
      *) return 0 ;;
    esac
    inner="$(marker_added_on "$3")" && [ -n "$inner" ] || return 0
    line="$(git rev-list --parents -n 1 "$inner")" || return 0
    # shellcheck disable=SC2086
    set -- $line
    [ $# -gt 2 ] || break
    landing="$inner"
  done
  COPIES_LANDING="$landing"
  CUTOFF_STATE=landed
  LEGACY_BEFORE_SHA="$first"
}

landed_before_copies() {
  legacy_cutoff
  [ -n "$LEGACY_BEFORE_SHA" ] && is_ancestor "$1" "$LEGACY_BEFORE_SHA"
}

# Why a head is not legacy, as the tail of a REPORT-COPY reason, with what to do when the clone is the cause.
legacy_cutoff_reason() {
  legacy_cutoff
  case "$CUTOFF_STATE" in
    landed) printf 'is not in the history of LEGACY_BEFORE %s (the dev/build commit before %s, the landing that added the report copies)' "${LEGACY_BEFORE_SHA:0:12}" "${COPIES_LANDING:0:12}" ;;
    not-landed) printf 'is not in the history of LEGACY_BEFORE %s (local dev/build, where the report copies have not landed yet)' "${LEGACY_BEFORE_SHA:0:12}" ;;
    no-branch) printf 'cannot be placed before the report copies, because this clone has no local dev/build branch to read their landing from (to check an old landing here: git fetch origin dev/build:dev/build)' ;;
    *) printf 'cannot be placed before the report copies, because git cannot read where they landed on the first-parent line of local dev/build (check it: git log --first-parent refs/heads/dev/build -- %s)' "$COPIES_MARKER" ;;
  esac
}

cmd_legacy_before() {
  legacy_cutoff
  [ -n "$LEGACY_BEFORE_SHA" ] || fail "LEGACY-BEFORE: a head $(legacy_cutoff_reason), so no receipt without report copies reads its paths"
  printf '%s\n' "$LEGACY_BEFORE_SHA"
}
