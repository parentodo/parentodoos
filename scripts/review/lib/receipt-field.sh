#!/usr/bin/env bash
# Sourced by review-receipt.sh and rerecord-copies.sh: the readers both need.
# field: the value of the first "<key>": "<value>" field of a receipt file. record writes values with json_escape, which
# this does not undo, so a value with a backslash reads back changed and one with a quote reads back cut short.
field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" < "$2" | sed -n 1p; }

# The sha256 of a file's bytes, the name its copy has in the receipt store.
sha256_of() { { sha256sum < "$1" 2>/dev/null || shasum -a 256 < "$1"; } | cut -d' ' -f1; }

# RECEIPT_SCOPE: full for a receipt with no "scope" field, merge for record --merge-only (lib/merge-scope.sh). Any other
# value, an empty one too, fails with SCOPE_REASON: a field this tool cannot read must not count as the full range.
SCOPE_REASON=""
RECEIPT_SCOPE=""
receipt_scope() {
  RECEIPT_SCOPE=full
  grep -q '"scope"' < "$1" || return 0
  if [ "$(grep -c '"scope"' < "$1")" = 1 ] && [ "$(field scope "$1")" = merge ]; then RECEIPT_SCOPE=merge; return 0; fi
  SCOPE_REASON="SCOPE: $1 names a scope that is not \"merge\" (a receipt of the full range names none), so what its review covered is unknown, at $1:1. Fix: get that range reviewed and recorded again."
  return 1
}
