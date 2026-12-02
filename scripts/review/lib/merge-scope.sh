#!/usr/bin/env bash
MERGE_ONLY_ROW=8
MERGE_ONLY_DEPTH=0
MERGE_ONLY_SEEN=""
MERGE_FIRST=""

merge_only_shape() {
  local head="$1" base="$2" what="$3" line integ
  local -a parents
  MERGE_FIRST=""
  line="$(git rev-list --parents -n 1 "$head" 2>/dev/null || true)"
  read -r -a parents <<<"$line"
  if [ "${#parents[@]}" -ne 3 ]; then
    SCOPE_REASON="MERGE-ONLY: $what, but ${head:0:12} is not a merge of two parents, at $head. Fix: record the full range the reviewer read, without --merge-only."
    return 1
  fi
  MERGE_FIRST="${parents[1]}"
  if [ "$base" != "${parents[2]}" ]; then
    SCOPE_REASON="MERGE-ONLY: $what, but its range does not start at the merged-in parent ${parents[2]:0:12} of ${head:0:12}, at $head. Fix: record --merge-only --range ${parents[2]}..$head, or record the full range without --merge-only."
    return 1
  fi
  integ="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}' || true)"
  if [ -z "$integ" ] || ! is_ancestor "${parents[2]}" "$integ"; then
    SCOPE_REASON="MERGE-ONLY: $what, but the merged-in parent ${parents[2]:0:12} of ${head:0:12} is not in local dev/build, so the merge takes work that no receipt here shows as reviewed, at $head. Fix: record the full range the reviewer read, without --merge-only."
    return 1
  fi
}

merge_scope_rule() {
  local receipt="$1" covered="$2" head what first fork file out
  local -a own=()
  receipt_scope "$receipt" || return 1
  [ "$RECEIPT_SCOPE" = merge ] || return 0
  head="$(field headSha "$receipt")"
  what="$receipt is a merge-only receipt, whose review judges only the merge ${head:0:12}"
  if is_self_receipt "$receipt"; then
    SCOPE_REASON="MERGE-ONLY: a self receipt cannot be merge-only ($receipt), at $receipt:1. Fix: record the short merge review as an independent receipt."
    return 1
  fi
  if [ "$covered" != "$head" ]; then
    SCOPE_REASON="MERGE-ONLY: $what, so it covers only its own head and not ${covered:0:12}, at $receipt:1. Fix: get the range up to ${covered:0:12} reviewed and recorded without --merge-only."
    return 1
  fi
  merge_only_shape "$head" "$(field baseSha "$receipt")" "$what" || return 1
  first="$MERGE_FIRST"
  # The same head judged at the same depth gives the same answer, and every re-entry re-walks the row; a row past the
  # limit made the fallback paths of each level re-enter each other until the run took minutes. A refusal recorded here
  # (newline-framed "<head> <depth>=<reason>") is replayed at once instead.
  local key_entry="$head $covered $MERGE_ONLY_DEPTH="
  case $'\n'"$MERGE_ONLY_SEEN" in
    *$'\n'"$key_entry"*)
      SCOPE_REASON="${MERGE_ONLY_SEEN#*$'\n'"$key_entry"}"
      SCOPE_REASON="${SCOPE_REASON%%$'\n'*}"
      return 1 ;;
  esac
  if [ "$MERGE_ONLY_DEPTH" -ge "$MERGE_ONLY_ROW" ]; then
    SCOPE_REASON="MERGE-ONLY: $what, and under it are more than $MERGE_ONLY_ROW merge-only receipts in a row with no receipt of a full range, at $receipt:1. Fix: get the lane reviewed as a whole and record --range \$(scripts/review-receipt.sh range) without --merge-only."
    return 1
  fi
  for file in "$RECEIPTS_DIR/$first.json" "$RECEIPTS_DIR/$first.self.json"; do
    [ ! -f "$file" ] || own+=("$file")
  done
  if [ "${#own[@]}" -eq 0 ]; then
    SCOPE_REASON="MERGE-ONLY: $what, and its first parent ${first:0:12} has no APPROVE receipt of its own, so nothing here shows a review of the lane's work, at $receipt:1. Fix: get the lane head $first reviewed and recorded, or have the whole range reviewed and record it without --merge-only."
    return 1
  fi
  fork="$(git merge-base "$first" "$(field baseSha "$receipt")" 2>/dev/null || true)"
  if [ -z "$fork" ]; then
    SCOPE_REASON="MERGE-ONLY: $what, and its first parent ${first:0:12} shares no history with the merged-in parent, so no receipt of the lane can be checked from where it left dev/build, at $receipt:1. Fix: have the whole range reviewed and record it without --merge-only."
    return 1
  fi
  if out="$(MERGE_ONLY_DEPTH=$((MERGE_ONLY_DEPTH + 1)); verify_with "$first" "$fork" "${own[@]}" 2>&1 >/dev/null)"; then return 0; fi
  out="${out#"$PROG: "}"
  case "$out" in
    MERGE-ONLY:*|SCOPE:*) SCOPE_REASON="$out" ;;
    *) SCOPE_REASON="MERGE-ONLY: $what, and its first parent ${first:0:12} is not covered from where the lane left dev/build (${fork:0:12}) by a receipt of its own: $out, at $receipt:1. Fix: get the lane head $first reviewed and recorded from that commit, or have the whole range reviewed and record it without --merge-only." ;;
  esac
  MERGE_ONLY_SEEN="$MERGE_ONLY_SEEN"$'\n'"$key_entry${SCOPE_REASON//$'\n'/ }"
  return 1
}
