#!/usr/bin/env bash
# field: the value of the first "<key>": "<value>" field of a receipt file. record writes values with json_escape, which
# this does not undo, so a value with a backslash reads back changed and one with a quote reads back cut short.
field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" < "$2" | sed -n 1p; }

sha256_of() { { sha256sum < "$1" 2>/dev/null || shasum -a 256 < "$1"; } | cut -d' ' -f1; }

SCOPE_REASON=""
RECEIPT_SCOPE=""
receipt_scope() {
  RECEIPT_SCOPE=full
  grep -q '"scope"' < "$1" || return 0
  if [ "$(grep -c '"scope"' < "$1")" = 1 ] && [ "$(field scope "$1")" = merge ]; then RECEIPT_SCOPE=merge; return 0; fi
  SCOPE_REASON="SCOPE: $1 names a scope that is not \"merge\" (a receipt of the full range names none), so what its review covered is unknown, at $1:1. Fix: get that range reviewed and recorded again."
  return 1
}
