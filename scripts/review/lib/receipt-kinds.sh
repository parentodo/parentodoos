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

# receipt_named <file> <head>: whether the file has a receipt name of the kind table for that head. A store file is a
# receipt of head only under the name record and import give it.
receipt_named() { local name="${1##*/}"; receipt_name_kind "$name" && [ "${name%%.*}" = "$2" ]; }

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
# own base for a self receipt, and no landing for an attack receipt.
receipt_admits() {
  local file="$1" from="$2" to="$3" kind head rejected base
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
    attack)
      if [ -z "$from" ]; then
        ADMIT_REASON="ATTACK-LANDING: ${file##*/} is an attack receipt, and what it may cover depends on the landing; $to was given with no landing to judge. Fix: check the landing itself: review-receipt.sh verify --report --base <first parent> <merge or landed commit>."
        return 1
      fi
      # The brief and the judge of the receipt are read at its base, which the receipt itself names, so that base must
      # be a commit the landing already holds.
      base="$(field baseSha "$file")"
      if ! is_ancestor "$base" "$from"; then
        ADMIT_REASON="ATTACK-BASE: ${file##*/} names base $base, which is not in the history of ${from:0:12}, the commit this landing lands on; an attack receipt is judged and its prompt checked at its base, so the base must be a commit the landing already holds. Fix: record the receipt again with --range \$(scripts/review-receipt.sh range), or get an independent review."
        return 1
      fi
      # The proof and the reports hold on every path, also where only plain verify runs. Then the landing is judged
      # by the tool of the commit it lands on, and the receipt's own range by the tool of its base: commit by commit a
      # fast-forward can stay under a tier that the whole lane is over.
      attack_stored_rule "$file" || { ADMIT_REASON="$RULE_REASON"; return 1; }
      if ! judge_at "$from" "$from" "$to"; then
        ADMIT_REASON="$JUDGE_REASON"
        [ "$from..$to" = "$base..$head" ] || ADMIT_REASON+=" (receipt ${file##*/} was recorded on $base..$head)"
        return 1
      fi
      ADMIT_NOTE="; landing $JUDGE_TIER $JUDGE_TOKENS by the tool at ${from:0:12}"
      [ "$from..$to" = "$base..$head" ] || judge_at "$base" "$base" "$head" || { ADMIT_REASON="$JUDGE_REASON"; return 1; }
      ;;
  esac
}

# judge_at <commit> <from> <to>: whether the tool as it was at <commit> lets an attack receipt cover <from>..<to>. The
# judge is read from history, so a lane that edits the floor, the tier tool or a pin in its own range does not change
# what judges that range. A commit whose tool has no admit-attack cannot judge (ATTACK-JUDGE). Sets JUDGE_TIER and
# JUDGE_TOKENS, or JUDGE_REASON.
judge_at() {
  local commit="$1" from="$2" to="$3" tmp out status=0
  JUDGE_TIER=""; JUDGE_TOKENS=""; JUDGE_REASON=""
  tmp="$(mktemp -d)"
  if ! git archive "$commit" scripts/review scripts/verify 2>/dev/null | tar -x -C "$tmp" 2>/dev/null; then
    rm -rf "$tmp"
    JUDGE_REASON="ATTACK-JUDGE: commit ${commit:0:12} holds no scripts/review and scripts/verify, so nothing can judge an attack receipt on $from..$to. Fix: get an independent review."
    return 1
  fi
  out="$(bash "$tmp/scripts/review/review-receipt.sh" admit-attack "$from" "$to" 2>&1)" || status=$?
  rm -rf "$tmp"
  if [ "$status" -eq 0 ]; then
    JUDGE_TIER="$(sed -n 1p <<< "$out")"; JUDGE_TOKENS="$(sed -n 2p <<< "$out")"
    case "$JUDGE_TIER" in T0|T1|T2) return 0 ;; esac
  fi
  case "$out" in
    "$PROG: ATTACK-FLOOR:"*|"$PROG: ATTACK-TIER:"*) JUDGE_REASON="${out#"$PROG: "} (judged by the tool at ${commit:0:12})" ;;
    *) JUDGE_REASON="ATTACK-JUDGE: the tool at ${commit:0:12} cannot judge an attack receipt on $from..$to (it said: ${out:0:200}). Fix: merge dev/build into the lane so that its base holds the attack judge, or get an independent review." ;;
  esac
  return 1
}

# admit-attack <from> <to>: the floor and the tier of THIS copy of the tool on a range; prints the three tier lines. It
# is what judge_at runs in the copy it takes from history.
# admit-attack: the author's preview. The range of "range", judged by the tool at its base as record and every landing
# check do.
cmd_admit_attack() {
  if [ $# -eq 2 ]; then
    attack_eligible "$(resolve_commit "$1")" "$(resolve_commit "$2")" || fail "$ATTACK_REASON"
    printf '%s\n%s\n%s\n' "$TIER" "$TIER_TOKENS" "$TIER_SENTENCE"
    return 0
  fi
  [ $# -eq 0 ] || fail "admit-attack takes no argument, or <from> <to>"
  local range base
  range="$(cmd_range)"
  base="${range%%..*}"
  judge_at "$base" "$base" "${range#*..}" || fail "$JUDGE_REASON"
  printf '%s\n%s\nattack receipt allowed on %s (judged by the tool at %s)\n' "$JUDGE_TIER" "$JUDGE_TOKENS" "$range" "${base:0:12}"
}
