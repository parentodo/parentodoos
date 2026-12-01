#!/usr/bin/env bash
# Sourced by review-receipt.sh: stacked lanes covered by a chain of receipts instead of one.
# A chain R1..Rn covers want..anchor when R(i+1)'s base is Ri's head (the same SHA), R1's base is in want's history
# and Rn's head is anchor. Every commit under anchor and not under want then lies in exactly one link's range. Each
# link passes the checks a lone receipt passes, a self link is self-eligible over its own range, and what the chain
# lands is judged as a whole (chain_landing_ok).
CHAIN_MAX=8

# record_link_rules <base> <head> <self 0|1> <verdict>: an empty range joins nothing, and a self APPROVE cannot pass an
# independent REQUEST_CHANGES at its head. verify refuses both too; record says so before a receipt is written.
record_link_rules() {
  [ "$1" != "$2" ] || { CHAIN_REASON="range $1..$2 is empty, so there is nothing to review"; return 1; }
  [ "$3" -eq 0 ] || [ "$4" != APPROVE ] || [ -z "$(independent_rejection "$2")" ] \
    || { CHAIN_REASON="$2 has an independent REQUEST_CHANGES receipt ($(independent_rejection "$2")), so a self receipt cannot approve it"; return 1; }
}

chain_named() {
  local name="${1##*/}" suffix=.json
  ! is_self_receipt "$1" || suffix=.self.json
  [ "$name" = "$2$suffix" ]
}

# One link: file f. Sets CHAIN_REASON when it fails.
chain_link_ok() {
  local f="$1" b h
  b="$(field baseSha "$f")"
  h="$(field headSha "$f")"
  [ "$(field verdict "$f")" = APPROVE ] || { CHAIN_REASON="link $f is not APPROVE"; return 1; }
  [[ "$b" =~ ^[0-9a-f]{40}$ ]] && [[ "$h" =~ ^[0-9a-f]{40}$ ]] || { CHAIN_REASON="link $f names no full base and head SHA"; return 1; }
  chain_named "$f" "$h" || { CHAIN_REASON="link $f is not named for its head $h"; return 1; }
  # A merge-only link is valid only where merge_scope_rule says so (its first parent has its own receipt); a row of
  # merge-only receipts is fine, but one over a lane with no receipt is not.
  receipt_scope "$f" || { CHAIN_REASON="$SCOPE_REASON"; return 1; }
  if [ "$RECEIPT_SCOPE" = merge ]; then merge_scope_rule "$f" "$h" || { CHAIN_REASON="$SCOPE_REASON"; return 1; }; fi
  { [ "$b" != "$h" ] && is_ancestor "$b" "$h"; } || { CHAIN_REASON="link $f: its base is not below its head"; return 1; }
  if is_self_receipt "$f"; then
    [ -z "$(independent_rejection "$h")" ] || { CHAIN_REASON="an independent receipt rejects ${h:0:12}"; return 1; }
    self_eligible "$b" "$h" || { CHAIN_REASON="$SELF_REASON"; return 1; }
  fi
}

# One review cannot stand for two links: no two links name the same report path or the same report bytes.
chain_reports_distinct() {
  local f p seen=$'\n' key
  for f in "$@"; do
    p="$(field reportPath "$f")"
    for key in "path:$p" "blob:$( [ ! -f "$p" ] || git hash-object --no-filters -- "$p")"; do
      [ "$key" != "blob:" ] || continue
      case "$seen" in *$'\n'"$key"$'\n'*) CHAIN_REASON="two links share one review report ($p)"; return 1 ;; esac
      seen="$seen$key"$'\n'
    done
  done
}

# receipt_chain <anchor> <want>: walk back from anchor through the store. Each link is <head>.json, else
# <head>.self.json, so a chain ends exactly at anchor and every join is an exact SHA; a head strictly inside a link
# could carry code that link's diff never shows. The walk stops at the first base under want. On success CHAIN_LINKS
# holds the links (last first) and CHAIN_FIRST_BASE the first link's base. CHAIN_REASON names why no chain covers.
receipt_chain() {
  local anchor="$1" want="$2" b="$1" f n=0
  local -a links=()
  CHAIN_LINKS=()
  CHAIN_REASON=""
  ! is_ancestor "$anchor" "$want" || return 1
  [ -z "$(independent_rejection "$anchor")" ] || { CHAIN_REASON="an independent receipt rejects ${anchor:0:12}"; return 1; }
  while ! is_ancestor "$b" "$want"; do
    n=$((n + 1))
    [ "$n" -le "$CHAIN_MAX" ] || { CHAIN_REASON="chain is longer than $CHAIN_MAX links"; return 1; }
    f="$RECEIPTS_DIR/$b.json"
    [ -f "$f" ] || f="$RECEIPTS_DIR/$b.self.json"
    [ -f "$f" ] || { CHAIN_REASON="no receipt ends at ${b:0:12}, so the chain has a gap"; return 1; }
    [ "$(field headSha "$f")" = "$b" ] || { CHAIN_REASON="$f does not end at ${b:0:12}"; return 1; }
    chain_link_ok "$f" || return 1
    links+=("$f")
    b="$(field baseSha "$f")"
  done
  chain_reports_distinct "${links[@]}" || return 1
  CHAIN_LINKS=("${links[@]}")
  CHAIN_FIRST_BASE="$b"
}

# chain_landing_ok <from> <to>: what lands is diff(from, to). A path no link changed is a stale copy that reverts
# <from>. A path no independent link changed in its part not yet under <from> was read by no reviewer, so it must be
# one a self receipt may cover, judged on from..to as a single self receipt is (lib/chain-landing.js lists both).
chain_landing_ok() {
  # LC_ALL=C: a UTF-8 locale makes read -d '' lose the record after a name that ends in a lead byte (self_eligible too).
  local LC_ALL=C
  local from="$1" to="$2" root f p key end="" list="" only=$'\n'
  local -a spec=()
  root="$(git rev-parse --show-toplevel)" || { CHAIN_REASON="cannot find the worktree root to list what lands"; return 1; }
  for f in "${CHAIN_LINKS[@]}"; do
    if is_self_receipt "$f"; then spec+=(self); else spec+=(independent); fi
    spec+=("$(field baseSha "$f")" "$(field headSha "$f")")
  done
  while IFS= read -r -d '' p; do
    printf -v key '%q' "$p"
    case "$end$p" in END-STALE|END-SELF) end="$p" ;; END-*) end=BAD ;; *) only="$only$key"$'\n'; list="$list  $key"$'\n' ;; esac
  done < <(cd "$root" && node "$SCRIPT_DIR/lib/chain-landing.js" "$from" "$to" "${spec[@]}")
  case "$end" in
    END-STALE) CHAIN_REASON="the merge lands paths no chain link changed (a stale copy from the lane):"$'\n'"$list"; return 1 ;;
    END-SELF) ;;
    *) CHAIN_REASON="cannot list what lands on ${from:0:12}..${to:0:12} (scripts/review/lib/chain-landing.js failed)"; return 1 ;;
  esac
  [ -z "$list" ] || self_eligible "$from" "$to" "$only" || { CHAIN_REASON="$SELF_REASON"; return 1; }
}

# chain_cover <anchor> <want> <landing to> <label>: a chain covers want..anchor and what lands on want..<landing to>
# passes. When a chain exists but its landing fails, CHAIN_LANDING_FAIL says why.
chain_cover() {
  receipt_chain "$1" "$2" || return 1
  chain_landing_ok "$2" "$3" || { CHAIN_LANDING_FAIL="$CHAIN_REASON"; return 1; }
  chain_print "$4"
}

chain_print() { printf '%s: APPROVE receipt chain of %s links from %s covers %s\n' "$PROG" "${#CHAIN_LINKS[@]}" "$CHAIN_FIRST_BASE" "$1"; }

# chain_reports_for <rev> <landing from> <landing to> <covering>: verify-report through a chain when no single receipt
# covers the landing. A receipt that names rev but starts above <landing from> is only the chain's last link, so every
# link's reports are read, and no chain is a refusal. Returns 1 when the caller's single receipt stands.
chain_reports_for() {
  [ -n "$2" ] || return 1
  [ -z "$4" ] || ! is_ancestor "$(field baseSha "$4")" "$2" || return 1
  ! chain_reports "$1" "$2" "$3" || return 0
  [ -z "$4" ] || fail "receipt $4 starts above ${2:0:12} and no receipt chain covers the landing${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
  return 1
}

# chain_reports <rev> <landing from> [<landing to>]: for verify-report, the chain to rev, what it lands, and then every
# link's report, each checked against its own head. Fails without output when no chain covers rev.
chain_reports() {
  local rev="$1" from="$2" to="${3:-$1}" file
  local -a links=()
  receipt_chain "$rev" "$from" && chain_landing_ok "$from" "$to" || return 1
  links=("${CHAIN_LINKS[@]}")
  for file in "${links[@]}"; do cmd_verify_report_one "$(field headSha "$file")"; done
}
