#!/usr/bin/env bash
# Sourced by review-receipt.sh: stacked lanes covered by a chain of receipts instead of one.
# A chain R1..Rn covers want..anchor when R(i+1)'s base is Ri's head (the same SHA), R1's base is in want's history
# and anchor is inside Rn. Every commit under anchor and not under want then lies in exactly one link's range. Each
# link passes the checks a lone receipt passes; a self link is self-eligible over its own range, and the last one over
# base..anchor, the part that lands.
CHAIN_MAX=8

# record_link_rules <base> <head> <self 0|1>: an empty range joins nothing, and a self receipt cannot approve past an
# independent REQUEST_CHANGES at its head. verify refuses both too; record says so before a receipt is written.
record_link_rules() {
  [ "$1" != "$2" ] || { CHAIN_REASON="range $1..$2 is empty, so there is nothing to review"; return 1; }
  [ "$3" -eq 0 ] || [ -z "$(independent_rejection "$2")" ] \
    || { CHAIN_REASON="$2 has an independent REQUEST_CHANGES receipt ($(independent_rejection "$2")), so a self receipt cannot approve it"; return 1; }
}

chain_named() {
  local name="${1##*/}" suffix=.json
  ! is_self_receipt "$1" || suffix=.self.json
  [ "$name" = "$2$suffix" ]
}

# One link: file f, ending at seg_end (its head, or the anchor for the last link). Sets CHAIN_REASON when it fails.
chain_link_ok() {
  local f="$1" seg_end="$2" b h
  b="$(field baseSha "$f")"
  h="$(field headSha "$f")"
  [ "$(field verdict "$f")" = APPROVE ] || { CHAIN_REASON="link $f is not APPROVE"; return 1; }
  [[ "$b" =~ ^[0-9a-f]{40}$ ]] && [[ "$h" =~ ^[0-9a-f]{40}$ ]] || { CHAIN_REASON="link $f names no full base and head SHA"; return 1; }
  chain_named "$f" "$h" || { CHAIN_REASON="link $f is not named for its head $h"; return 1; }
  { [ "$b" != "$h" ] && is_ancestor "$b" "$h"; } || { CHAIN_REASON="link $f: its base is not below its head"; return 1; }
  if is_self_receipt "$f"; then
    [ -z "$(independent_rejection "$h")" ] || { CHAIN_REASON="an independent receipt rejects ${h:0:12}"; return 1; }
    self_eligible "$b" "$seg_end" || { CHAIN_REASON="$SELF_REASON"; return 1; }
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

# receipt_chain <anchor> <want> <receipt files...>: the files are the candidates for the last link; earlier links are
# looked up by name, <base>.json before <base>.self.json. On success CHAIN_LINKS holds the links (last first),
# CHAIN_FIRST_BASE the first link's base and CHAIN_ALL_SELF 1 when every link is a self receipt. CHAIN_REASON names
# why the last candidate that started a chain failed, and stays empty when no receipt could end one.
receipt_chain() {
  local anchor="$1" want="$2" last b f n listed
  shift 2
  CHAIN_LINKS=()
  CHAIN_REASON=""
  # A rejection of the commit that lands stands even when a self link runs past it.
  [ -z "$(independent_rejection "$anchor")" ] || { CHAIN_REASON="an independent receipt rejects ${anchor:0:12}"; return 1; }
  local -a cands=()
  # The receipts that can end a chain at anchor are among those that can cover it, which one pass lists.
  if listed="$(covering_candidates "$anchor" "$@")"; then
    while IFS= read -r f; do [ -z "$f" ] || cands+=("$f"); done <<<"$listed"
  else
    cands=("$@")
  fi
  for last in ${cands[@]+"${cands[@]}"}; do
    [ "$(field verdict "$last")" = APPROVE ] || continue
    b="$(field baseSha "$last")"
    [[ "$b" =~ ^[0-9a-f]{40}$ ]] && [ "$b" != "$anchor" ] || continue
    { is_ancestor "$b" "$anchor" && is_ancestor "$anchor" "$(field headSha "$last")"; } || continue
    ! is_ancestor "$b" "$want" || continue
    chain_link_ok "$last" "$anchor" || continue
    local -a links=("$last")
    n=1
    while ! is_ancestor "$b" "$want"; do
      n=$((n + 1))
      [ "$n" -le "$CHAIN_MAX" ] || { CHAIN_REASON="chain is longer than $CHAIN_MAX links"; continue 2; }
      f="$RECEIPTS_DIR/$b.json"
      [ -f "$f" ] || f="$RECEIPTS_DIR/$b.self.json"
      [ -f "$f" ] || { CHAIN_REASON="no receipt ends at ${b:0:12}, so the chain has a gap"; continue 2; }
      [ "$(field headSha "$f")" = "$b" ] || { CHAIN_REASON="$f does not end at ${b:0:12}"; continue 2; }
      chain_link_ok "$f" "$b" || continue 2
      links+=("$f")
      b="$(field baseSha "$f")"
    done
    chain_reports_distinct "${links[@]}" || continue
    CHAIN_ALL_SELF=1
    for f in "${links[@]}"; do is_self_receipt "$f" || CHAIN_ALL_SELF=0; done
    CHAIN_LINKS=("${links[@]}")
    CHAIN_FIRST_BASE="$b"
    return 0
  done
  return 1
}

# chain_landing_ok <first parent> <merge> <merged parent>: the merge lands diff(first parent, merge), and every path in
# it must be one the chain changed (diff(first base, merged parent)). Any other is a stale copy from the lane that
# reverts the first parent and that no link read.
chain_landing_ok() {
  local first_parent="$1" rev="$2" merged="$3" root landed changed extra
  root="$(git rev-parse --show-toplevel)" || { CHAIN_REASON="cannot find the worktree root to list what the merge lands"; return 1; }
  landed="$(cd "$root" && node "$SCRIPT_DIR/../verify/lib/changed-paths.js" --from "$first_parent" --to "$rev")" \
    && changed="$(cd "$root" && node "$SCRIPT_DIR/../verify/lib/changed-paths.js" --from "$CHAIN_FIRST_BASE" --to "$merged")" \
    || { CHAIN_REASON="cannot list the paths the merge lands (scripts/verify/lib/changed-paths.js failed)"; return 1; }
  landed="$(printf '%s\n' "$landed" | LC_ALL=C sort)" && changed="$(printf '%s\n' "$changed" | LC_ALL=C sort)" \
    && extra="$(LC_ALL=C comm -23 <(printf '%s\n' "$landed") <(printf '%s\n' "$changed"))" \
    || { CHAIN_REASON="cannot compare the paths the merge lands with the paths the chain changed"; return 1; }
  extra="${extra#$'\n'}"
  [ -z "$extra" ] || { CHAIN_REASON="the merge lands paths no chain link changed (a stale copy from the lane):"$'\n'"$extra"; return 1; }
  [ "$CHAIN_ALL_SELF" = 0 ] || self_eligible "$first_parent" "$rev" || { CHAIN_REASON="$SELF_REASON"; return 1; }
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

# chain_reports <rev> <landing from> [<landing to>]: for verify-report, the chain from the whole store and then every
# link's report, each checked against its own head. Fails without output when no chain covers rev.
chain_reports() {
  local rev="$1" from="$2" to="$3" file
  local -a store=() links=()
  for file in "$RECEIPTS_DIR"/*.json; do [ ! -f "$file" ] || store+=("$file"); done
  [ "${#store[@]}" -gt 0 ] && receipt_chain "$rev" "$from" "${store[@]}" || return 1
  [ -z "$to" ] || chain_landing_ok "$from" "$to" "$rev" || return 1
  links=("${CHAIN_LINKS[@]}")
  for file in "${links[@]}"; do cmd_verify_report_one "$(field headSha "$file")"; done
}
