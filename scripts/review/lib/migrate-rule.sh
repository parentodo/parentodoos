#!/usr/bin/env bash
# Sourced by review-receipt.sh: the --migrate rule of record. A migration only completes a receipt that already exists,
# with the same judged fields, so it can never turn a stale tool into a new judgment; it exists so a new receipt rule
# (the report copies of K9a) can reach reviews recorded before it. Uses fail, field, RECEIPTS_DIR and
# PARENTODO_MIGRATE_FROM from the caller.
migrate_rule() { # <self> <head sha> <base sha> <reviewer> <author> <verdict>
  local self="$1" head_sha="$2" base_sha="$3" reviewer="$4" author="$5" verdict="$6"
  # The receipt may sit in a trusted store another directory names (rerecord-copies records into a scratch store).
  local old_dir="${PARENTODO_MIGRATE_FROM:-$RECEIPTS_DIR}" suffix="" old
  [ "$self" -eq 1 ] && suffix=".self"
  old="$old_dir/$head_sha$suffix.json"
  [ -f "$old" ] || fail "MIGRATE: there is no receipt of $head_sha at $old_dir, and a migration only completes a review that is already recorded. Fix: record the range as usual, without --migrate."
  [ "$(field baseSha "$old")" = "$base_sha" ] || fail "MIGRATE: $old names baseSha $(field baseSha "$old"), and this record would set $base_sha, so its reports are not the ones reviewed. Fix: record with the fields of the existing receipt, or get a new review."
  [ "$(field headSha "$old")" = "$head_sha" ] || fail "MIGRATE: $old names headSha $(field headSha "$old"), and this record would set $head_sha."
  [ "$(field reviewer "$old")" = "$reviewer" ] || fail "MIGRATE: $old names reviewer $(field reviewer "$old"), and this record would set $reviewer, so its reports are not the ones reviewed."
  [ "$(field verdict "$old")" = "$verdict" ] || fail "MIGRATE: $old names verdict $(field verdict "$old"), and this record would set $verdict, so its reports are not the ones reviewed."
  if [ "$self" -eq 0 ]; then
    [ "$(field author "$old")" = "$author" ] || fail "MIGRATE: $old names author $(field author "$old"), and this record would set $author, so its reports are not the ones reviewed."
  fi
}
