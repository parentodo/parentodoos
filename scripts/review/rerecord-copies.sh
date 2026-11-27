#!/usr/bin/env bash
# Records a receipt of <head> written before the report copies again with this tool, from the receipt's own fields:
# the same range, reviewer, author, verdict, review report and lane report. The receipt then has reportSha256 and
# laneReportSha256. This is no new review. record reads the report files again and runs its rules on them, so a report
# changed since the review must still pass those rules, and the copy it keeps is the file as it is now.
# Run it from a worktree whose scripts/review is dev/build's; record refuses another copy (TOOL-STALE).
#   rerecord-copies.sh <head>
set -euo pipefail

PROG=rerecord-copies
fail() { printf '%s: %s\n' "$PROG" "$1" >&2; exit 1; }
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/review/lib/receipt-field.sh
source "$SCRIPT_DIR/lib/receipt-field.sh"

[ $# -eq 1 ] || fail "usage: rerecord-copies.sh <head>"
head="$(git rev-parse --verify --quiet "$1^{commit}")" || fail "unknown revision: $1"
store="${PARENTODO_REVIEW_RECEIPTS_DIR:-$(git rev-parse --path-format=absolute --git-common-dir)/parentodo-review-receipts}"

found=0
for receipt in "$store/$head.json" "$store/$head.self.json"; do
  [ -f "$receipt" ] || continue
  found=1
  if [ -n "$(field reportSha256 "$receipt")" ]; then
    printf '%s: %s already has report copies\n' "$PROG" "$receipt"
    continue
  fi
  base="$(field baseSha "$receipt")"
  [[ "$base" =~ ^[0-9a-f]{40}$ ]] && [ "$(field headSha "$receipt")" = "$head" ] \
    || fail "$receipt does not name base and head $head as full SHAs, so it is no receipt record wrote, at $receipt:1"
  args=(record --range "$base..$head" --verdict "$(field verdict "$receipt")" --allow-non-head)
  for key in reviewer reportPath author laneReportPath; do
    value="$(field "$key" "$receipt")"
    case "$value" in *\\*) fail "$receipt names $key with a backslash, which field() reads back changed, at $receipt:1. Fix: run record by hand with the value as the review used it." ;; esac
    [ -n "$value" ] || continue
    case "$key" in
      reviewer) args+=(--reviewer "$value") ;;
      reportPath) args+=(--report "$value") ;;
      author) [ "$receipt" = "$store/$head.self.json" ] || args+=(--author "$value") ;;
      laneReportPath) [ "$receipt" = "$store/$head.self.json" ] || args+=(--evidence "$value") ;;
    esac
  done
  [ "$receipt" != "$store/$head.self.json" ] || args+=(--self)
  PARENTODO_REVIEW_RECEIPTS_DIR="$store" "$BASH" "$SCRIPT_DIR/review-receipt.sh" "${args[@]}"
done
[ "$found" -eq 1 ] || fail "no receipt of $head in $store"
