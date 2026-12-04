#!/usr/bin/env bash
# Sourced by review-receipt.sh: the fast-path lookup cmd_verify tries before scanning every receipt.

# The receipts that can cover rev: the head contains rev's merged parent (or rev itself when it is no merge) and the
# base is in rev's history. Both cover paths need both, and check them again. Receipts naming no commit are kept so
# the checks below judge them as before. Fails, listing nothing, when any receipt is empty, unreadable, has a base or
# head that is not a full SHA, or holds an unclosed string: the full scan calls such a receipt malformed, and skipping
# it here would accept what that scan refuses. A fixed number of processes, however many receipts there are. awk
# needs FILENAME, so the receipt paths are awk operands; each must be absolute, which no awk assignment (x=y) or
# option (-v) can be.
covering_candidates() {
  local rev="$1" anchor parsed commits file
  shift
  for file in "$@"; do case "$file" in /*) ;; *) return 1 ;; esac; done
  anchor="$(git rev-parse --verify --quiet "$rev^2" || printf '%s' "$rev")"
  parsed="$(LC_ALL=C awk '
    function sha(s) { return length(s) == 40 && s !~ /[^0-9a-f]/ }
    function out() { if (f != "") { if (!sha(b) || !sha(h)) bad = 1; print f "\t" b "\t" h } }
    function value(key,   s) { s = $0; sub(".*\"" key "\": *\"", "", s); if (s !~ /"/) bad = 1; sub(/".*/, "", s); return s }
    FNR == 1 { out(); f = FILENAME; b = ""; h = "" }
    /": *"/ && !/": *"[^"]*"/ { bad = 1 }
    b == "" && /"baseSha": *"/ { b = value("baseSha") }
    h == "" && /"headSha": *"/ { h = value("headSha") }
    END { out(); exit bad }' "$@")" || return 1
  [ "$(printf '%s\n' "$parsed" | wc -l | tr -d ' ')" -eq $# ] || return 1
  commits="$(printf '%s\n' "$parsed" | cut -f2,3 | tr '\t' '\n' | sed '/^$/d' | sort -u \
    | git cat-file --batch-check='%(objectname) %(objecttype)' | awk '$2 == "commit" { print $1 }')"
  # Each input starts with a label line, so an empty one still counts as a part.
  LC_ALL=C awk -F'\t' '
    FNR == 1 { part++; next }
    part == 1 { commit[$0] = 1; next }
    part == 2 { below[$0] = 1; next }
    part == 3 { history[$0] = 1; next }
    part == 4 { base[$1] = $2; head[$1] = $3; next }
    (!commit[head[$0]] || below[head[$0]]) && (!commit[base[$0]] || history[base[$0]]) { print }' \
    <(echo commits; printf '%s\n' "$commits") \
    <(echo descendants; printf '%s\n' "$anchor"
      [ -z "$commits" ] || { printf '^%s\n' "$anchor"; printf '%s\n' "$commits"; } | git rev-list --ancestry-path --stdin) \
    <(echo history; git rev-list "$rev") \
    <(echo receipts; printf '%s\n' "$parsed") \
    <(echo files; printf '%s\n' "$@")
}
