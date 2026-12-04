#!/usr/bin/env bash
COPIES_MARKER=scripts/review/lib/report-store.sh
CUTOFF_STEPS=16

CUTOFF_STATE=""
LEGACY_BEFORE_SHA=""
COPIES_LANDING=""

marker_added_on() {
  local walk
  walk="$(git rev-list --first-parent "$1" -- ":(top)$COPIES_MARKER")" || return 1
  printf '%s\n' "${walk##*$'\n'}"
}

legacy_cutoff() {
  [ -z "$CUTOFF_STATE" ] || return 0
  local tip landing inner line first="" steps=0
  local -a parents
  tip="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}')" || { CUTOFF_STATE=no-branch; return 0; }
  CUTOFF_STATE=unreadable
  landing="$(marker_added_on "$tip")" || return 0
  if [ -z "$landing" ]; then
    git cat-file -e "$tip:$COPIES_MARKER" 2>/dev/null && return 0
    CUTOFF_STATE=not-landed
    LEGACY_BEFORE_SHA="$tip"
    return 0
  fi
  while :; do
    steps=$((steps + 1))
    [ "$steps" -le "$CUTOFF_STEPS" ] || return 0
    line="$(git rev-list --parents -n 1 "$landing")" || return 0
    read -r -a parents <<<"$line"
    first="${parents[1]:-}"
    case ${#parents[@]} in
      1|2) break ;;
      3) ;;
      *) return 0 ;;
    esac
    inner="$(marker_added_on "${parents[2]}")" && [ -n "$inner" ] || return 0
    line="$(git rev-list --parents -n 1 "$inner")" || return 0
    read -r -a parents <<<"$line"
    [ "${#parents[@]}" -gt 2 ] || break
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

legacy_cutoff_reason() {
  legacy_cutoff
  case "$CUTOFF_STATE" in
    landed) printf 'is not in the history of LEGACY_BEFORE %s (the dev/build commit before %s, the landing that added the report copies)' "${LEGACY_BEFORE_SHA:0:12}" "${COPIES_LANDING:0:12}" ;;
    not-landed) printf 'is not in the history of LEGACY_BEFORE %s (local dev/build, where the report copies have not landed yet)' "${LEGACY_BEFORE_SHA:0:12}" ;;
    no-branch) printf 'cannot be placed before the report copies, because this clone has no local dev/build branch to read their landing from (to check an old landing here: git fetch origin dev/build:dev/build)' ;;
    *) printf 'cannot be placed before the report copies, because git cannot read where they landed on the first-parent line of local dev/build (check it: git log --first-parent refs/heads/dev/build -- ":(top)%s")' "$COPIES_MARKER" ;;
  esac
}

cmd_legacy_before() {
  legacy_cutoff
  [ -n "$LEGACY_BEFORE_SHA" ] || fail "LEGACY-BEFORE: a head $(legacy_cutoff_reason), so no receipt without report copies reads its paths"
  printf '%s\n' "$LEGACY_BEFORE_SHA"
}
