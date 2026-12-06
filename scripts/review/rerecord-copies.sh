#!/usr/bin/env bash
set -euo pipefail
# The pathspec env vars change what a pathspec such as ":(top)<path>" matches, and so where the legacy cutoff walk lands.
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

PROG=rerecord-copies
fail() { printf '%s: %s\n' "$PROG" "$1" >&2; exit 1; }
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/review/lib/receipt-field.sh
source "$SCRIPT_DIR/lib/receipt-field.sh"

USAGE="usage: rerecord-copies.sh --as <lane id> <head>"
as="" rev=""
while [ $# -gt 0 ]; do
  case "$1" in
    --as) [ $# -ge 2 ] || fail "--as needs a value"; as="$2"; shift 2 ;;
    -*) fail "unknown argument: $1" ;;
    *) [ -z "$rev" ] || fail "$USAGE"; rev="$1"; shift ;;
  esac
done
[ -n "$as" ] && [ -n "$rev" ] || fail "$USAGE"
# One git process reads the metadata and resolves the revision; the order it prints is pinned in
# review-receipt-git-budget.test.js. The metadata lines go to each child record call, which reads them no more.
meta="$(git rev-parse --path-format=absolute --git-dir --git-common-dir --git-path info/grafts --is-shallow-repository --verify --quiet "$rev^{commit}")" || fail "unknown revision: $rev"
FULL_GIT_META="${meta%$'\n'*}"
IFS=$'\n' read -r -d '' GIT_DIR_ABS common grafts shallow head <<<"$meta" || true
store="${PARENTODO_REVIEW_RECEIPTS_DIR:-$common/parentodo-review-receipts}"
CARRIED="baseSha headSha range reviewer author kind scope verdict reportPath laneReportPath laneStatus reportSha256 laneReportSha256"
copy_ok() {
  local sum
  sum="$(field "$2" "$1")"
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] && [ -f "$store/reports/$sum.md" ] && [ "$(sha256_of "$store/reports/$sum.md")" = "$sum" ]
}

tmp=""
completed=false; trap 'exit_status=$?; [ -z "$tmp" ] || rm -rf "$tmp"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

rerecord() {
  local receipt="$1" self="$2" kind owner key value old new
  local -a args
  kind="$(field kind "$receipt")"
  if [ "$self" -eq 1 ]; then
    [ "$kind" = self ] || fail "KIND: $receipt is named as a self receipt but has kind \"$kind\", at $receipt:1"
    owner=reviewer
  else
    [ -z "$kind" ] || [ "$kind" = independent ] || fail "KIND: $receipt is named as an independent receipt but has kind \"$kind\", at $receipt:1"
    owner=author
  fi
  [ "$(field "$owner" "$receipt")" = "$as" ] \
    || fail "RERECORD-OWNER: $receipt was recorded for the lane $(field "$owner" "$receipt") (its $owner), not $as, at $receipt:1. Fix: only that lane records it again; another session never does, even with the same fields. Ask that lane through the lead."
  if copy_ok "$receipt" reportSha256 && { [ -z "$(field laneReportPath "$receipt")" ] || copy_ok "$receipt" laneReportSha256; }; then
    printf '%s: %s already has report copies\n' "$PROG" "$receipt"
    return 0
  fi
  [[ "$(field baseSha "$receipt")" =~ ^[0-9a-f]{40}$ ]] && [ "$(field headSha "$receipt")" = "$head" ] \
    || fail "$receipt does not name base and head $head as full SHAs, so it is no receipt record wrote, at $receipt:1"
  args=(record --migrate --migrate-store "$store" --range "$(field baseSha "$receipt")..$head" --verdict "$(field verdict "$receipt")" --allow-non-head)
  for key in reviewer reportPath author laneReportPath; do
    value="$(field "$key" "$receipt")"
    case "$value" in *\\*) fail "$receipt names $key with a backslash, which field() reads back changed, at $receipt:1. Fix: run record by hand with the value as the review used it." ;; esac
    [ -n "$value" ] || continue
    case "$key" in
      reviewer) args+=(--reviewer "$value") ;;
      reportPath) args+=(--report "$value") ;;
      author) [ "$self" -eq 1 ] || args+=(--author "$value") ;;
      laneReportPath) [ "$self" -eq 1 ] || args+=(--evidence "$value") ;;
    esac
    case "$key:$value" in reportPath:/*|laneReportPath:/*|reviewer:*|author:*) ;; *)
      fail "$receipt names $key $value, a relative path, which record would read from this directory and not from the one the review used, at $receipt:1. Fix: run record by hand from that directory." ;;
    esac
  done
  [ "$self" -eq 0 ] || args+=(--self)
  receipt_scope "$receipt" || fail "$SCOPE_REASON"
  [ "$RECEIPT_SCOPE" != merge ] || args+=(--merge-only)
  tmp="$(mktemp -d "$store/.rerecord.XXXXXX")"
  PARENTODO_GIT_META="$FULL_GIT_META" PARENTODO_REVIEW_RECEIPTS_DIR="$tmp" "$BASH" "$SCRIPT_DIR/review-receipt.sh" "${args[@]}" > /dev/null
  new="$tmp/${receipt##*/}"
  for key in $CARRIED; do
    old="$(field "$key" "$receipt")"
    [ "$key" != kind ] || [ -n "$old" ] || old=independent
    case "$key" in laneStatus|reportSha256|laneReportSha256) [ -n "$old" ] || continue ;; esac
    [ "$old" = "$(field "$key" "$new")" ] \
      || fail "RERECORD-CHANGED: recording $receipt again would change $key from \"$old\" to \"$(field "$key" "$new")\", so its reports are not the ones reviewed, at $receipt:1. Fix: get a new review of $head."
  done
  mkdir -p "$store/reports"
  mv "$tmp"/reports/*.md "$store/reports/"
  mv "$new" "$receipt"
  rm -rf "$tmp"
  tmp=""
  printf '%s: recorded %s %s receipt for %s again, with report copies (%s)\n' "$PROG" "$(field kind "$receipt")" "$(field verdict "$receipt")" "$head" "$receipt"
}

found=0
if [ -f "$store/$head.json" ]; then found=1; rerecord "$store/$head.json" 0; fi
if [ -f "$store/$head.self.json" ]; then found=1; rerecord "$store/$head.self.json" 1; fi
[ "$found" -eq 1 ] || fail "no receipt of $head in $store"
completed=true
