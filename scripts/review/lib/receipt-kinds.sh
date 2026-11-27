# shellcheck shell=bash
# Sourced by review-receipt.sh: the receipt kinds, the list of the store, and what each kind needs before an APPROVE
# receipt covers a landing. Uses field, RECEIPTS_DIR, self_eligible and RULE_REASON from the caller.

# The kind table, in order of precedence. A receipt's file name gives its kind and its "kind" field must agree; an
# independent receipt recorded before kinds has no field. The attack name ends in no .json on purpose: a copy of this
# tool from before the attack kind reads *.json only, so it never takes an attack receipt for an independent review.
RECEIPT_TABLE="independent:.json attack:.attack self:.self.json"

receipt_suffix() {
  local row
  for row in $RECEIPT_TABLE; do [ "${row%%:*}" != "$1" ] || printf '%s' "${row#*:}"; done
}

# receipt_name_kind <file or name>: RECEIPT_KIND holds the kind the name stands for; 1 when it is no receipt name.
receipt_name_kind() {
  local name="${1##*/}" row stem
  RECEIPT_KIND=""
  for row in $RECEIPT_TABLE; do
    stem="${name%"${row#*:}"}"
    if [ "$stem" != "$name" ] && [[ "$stem" =~ ^[0-9a-f]{40}$ ]]; then RECEIPT_KIND="${row%%:*}"; return 0; fi
  done
  return 1
}

# receipt_kind <file>: RECEIPT_KIND holds the kind. A name outside the table, or a kind field that disagrees with the
# name, returns 1 with RULE_REASON: such a file covers nothing.
receipt_kind() {
  local written
  if ! receipt_name_kind "$1"; then
    RULE_REASON="RECEIPT-KIND: ${1##*/} is no receipt name (<head sha>.json, <head sha>.attack or <head sha>.self.json), so it covers nothing, at $1:1. Fix: record the receipt again with review-receipt.sh record."
    return 1
  fi
  written="$(field kind "$1")"
  [ "$written" != "$RECEIPT_KIND" ] || return 0
  if [ -z "$written" ] && [ "$RECEIPT_KIND" = independent ]; then return 0; fi
  RULE_REASON="RECEIPT-KIND: ${1##*/} is named as a receipt of kind $RECEIPT_KIND but its kind field says \"${written:0:40}\", so it covers nothing, at $1:1. Fix: record the receipt again with review-receipt.sh record --kind $RECEIPT_KIND."
  RECEIPT_KIND=""
  return 1
}

# receipt_files [<dir>]: RECEIPT_FILES holds every file of the store (or dir) with a receipt name, by precedence of
# kind and then by name. The only place that lists receipts, so no reader depends on the order of a glob.
receipt_files() {
  local dir="${1:-$RECEIPTS_DIR}" row file
  RECEIPT_FILES=()
  for row in $RECEIPT_TABLE; do
    for file in "$dir"/*"${row#*:}"; do
      [ -f "$file" ] && receipt_name_kind "$file" && [ "$RECEIPT_KIND" = "${row%%:*}" ] || continue
      RECEIPT_FILES+=("$file")
    done
  done
}

# receipts_at <head>: prints the receipts the store holds for this head, one a line, by precedence of kind.
receipts_at() {
  local row
  for row in $RECEIPT_TABLE; do
    [ ! -f "$RECEIPTS_DIR/$1${row#*:}" ] || printf '%s\n' "$RECEIPTS_DIR/$1${row#*:}"
  done
}

# head_rejection <head> <kind>: prints the first receipt at this head of a kind before <kind> whose verdict is not
# APPROVE. A rejection by a stronger review stands: an attack or self APPROVE at the same head does not cover past it.
head_rejection() {
  local head="$1" kind="$2" file
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    [ "$file" != "$RECEIPTS_DIR/$head$(receipt_suffix "$kind")" ] || return 0
    if [ "$(field verdict "$file")" != "APPROVE" ]; then printf '%s' "$file"; return 0; fi
  done <<< "$(receipts_at "$head")"
}

# receipt_admits <receipt> <from> <to>: whether this APPROVE receipt may cover the landing <from>..<to>. The one place
# that holds what each kind needs; callers pass a range and get yes, or ADMIT_REASON. ADMIT_REJECTED holds the
# rejecting receipt when that is the reason, and ADMIT_NOTE what a success line adds. An empty <from> is the receipt's
# own base for a self receipt.
receipt_admits() {
  local file="$1" from="$2" to="$3" kind head rejected
  ADMIT_REASON=""; ADMIT_REJECTED=""; ADMIT_NOTE=""
  receipt_kind "$file" || { ADMIT_REASON="$RULE_REASON"; return 1; }
  kind="$RECEIPT_KIND"
  [ "$kind" != independent ] || return 0
  head="$(field headSha "$file")"
  rejected="$(head_rejection "$head" "$kind")"
  if [ -n "$rejected" ]; then
    ADMIT_REJECTED="$rejected"
    ADMIT_REASON="verdict is $(field verdict "$rejected") for $head, not APPROVE ($rejected)"
    return 1
  fi
  case "$kind" in
    self) self_eligible "${from:-$(field baseSha "$file")}" "$to" || { ADMIT_REASON="$SELF_REASON"; return 1; } ;;
    *) ADMIT_REASON="ATTACK-JUDGE: this copy of review-receipt.sh cannot judge an attack receipt ($file). Fix: get an independent review."; return 1 ;;
  esac
}
