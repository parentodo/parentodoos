#!/usr/bin/env bash
# Records a receipt of <head> written before the report copies again with this tool, from the receipt's own fields:
# the same range, reviewer, author, verdict, review report and lane report. The receipt then has reportSha256 and
# laneReportSha256. This is no new review. record reads the report files again and runs its rules on them, so a report
# changed since the review must still pass those rules, and the copy it keeps is the file as it is now.
# Only the lane that recorded the receipt records it again: --as names that lane, and it must be the receipt's author
# (independent) or reviewer (self). That stops a mistake, not a forgery: any session can type the id.
# record runs into a temporary store first, and the receipt is replaced only when every field record writes from its
# arguments, and the lane status line, came out unchanged.
# Run it from a worktree whose scripts/review is dev/build's; record refuses another copy (TOOL-STALE).
#   rerecord-copies.sh --as <lane id> <head>
set -euo pipefail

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
head="$(git rev-parse --verify --quiet "$rev^{commit}")" || fail "unknown revision: $rev"
store="${PARENTODO_REVIEW_RECEIPTS_DIR:-$(git rev-parse --path-format=absolute --git-common-dir)/parentodo-review-receipts}"
CARRIED="baseSha headSha range reviewer author kind scope verdict reportPath laneReportPath laneStatus reportSha256 laneReportSha256"
# The store holds the copy a hash field names, with those bytes.
copy_ok() {
  local sum
  sum="$(field "$2" "$1")"
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] && [ -f "$store/reports/$sum.md" ] && [ "$(sha256_of "$store/reports/$sum.md")" = "$sum" ]
}

tmp=""
trap '[ -z "$tmp" ] || rm -rf "$tmp"' EXIT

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
  args=(record --range "$(field baseSha "$receipt")..$head" --verdict "$(field verdict "$receipt")" --allow-non-head)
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
  PARENTODO_REVIEW_RECEIPTS_DIR="$tmp" "$BASH" "$SCRIPT_DIR/review-receipt.sh" "${args[@]}" > /dev/null
  new="$tmp/${receipt##*/}"
  for key in $CARRIED; do
    old="$(field "$key" "$receipt")"
    [ "$key" != kind ] || [ -n "$old" ] || old=independent
    # A field the old receipt lacks is what the re-record adds: laneStatus (a receipt from before the Lane-Status line)
    # and the hashes. A hash it has names the reviewed bytes, so the file at the path must still hash to it.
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
