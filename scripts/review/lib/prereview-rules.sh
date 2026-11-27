# shellcheck shell=bash
# Pre-review attack: before a lane reports DONE-VERIFIED, a fresh subagent that did not write the change attacks it with
# the standard brief (scripts/review/prereview-brief.md). The lane report proves it with its last section of this shape:
#   ## Pre-review attack
#   Head: <the 40-character head sha it attacked>
#   Attacker: agent:<runtime>:<id> (model <model>)      (one line per attacker)
#   Tried: <what it tried>
#   Proved: <what it proved, or none>
# The section ends at the next "## " heading or the Lane-Status line. Receipts whose head is in the history of
# LEGACY_BEFORE (lib/report-store.sh) predate this rule.
PREREVIEW_SHAPE='"## Pre-review attack", then "Head: <head sha>", "Attacker: agent:<runtime>:<id> (model <model>)" (one per attacker, never the author or the reviewer), "Tried: <what it tried>" and "Proved: <what it proved, or none>"'
PREREVIEW_ATTACKER='^Attacker: (agent:[a-z0-9-]+:[A-Za-z0-9_-]+)( .*)?$'

# PREREVIEW_SINCE, the commit that added this rule. The rule binds a LANDING: one that descends from it (the landing is the
# merge or fast-forward target, or the revision itself) needs the section; a landing that does not keeps the check it
# landed under, so a landing that predates the rule never turns red. The pin cannot hold the sha of the commit that moves
# it, so it names the commit that added the rule. A clone without the commit applies the rule (fail closed).
PREREVIEW_SINCE=9026205727c9d7d4e6f3b276fbcce86ccffd11fc

prereview_applies() {
  local head="$1"
  ! { git cat-file -e "$LEGACY_BEFORE^{commit}" 2>/dev/null && is_ancestor "$head" "$LEGACY_BEFORE"; }
}

# prereview_landing_applies <landing>: the rule binds the landing, so one that does not descend from PREREVIEW_SINCE keeps
# the check it landed under. A clone without the pin commit applies it.
prereview_landing_applies() {
  ! { git cat-file -e "$PREREVIEW_SINCE^{commit}" 2>/dev/null && ! is_ancestor "$PREREVIEW_SINCE" "$1"; }
}

# prereview_rule <report> <head> <author> <reviewer>: on success PREREVIEW_ATTACKERS holds the attacker ids, one a line.
prereview_rule() {
  local report="$1" head="$2" author="$3" reviewer="$4" start section line id tried="" proved="" seen_head=""
  PREREVIEW_ATTACKERS=""
  local fix="Fix: a fresh subagent that did not write the change attacks head $head with the brief from 'review-receipt.sh prereview-brief --head $head', and the lane report ends with a section $PREREVIEW_SHAPE, before its Lane-Status line."
  start="$(grep -naxF '## Pre-review attack' < "$report" | tail -1 | cut -d: -f1)"
  if [ -z "$start" ]; then
    RULE_REASON="REPORT-PREREVIEW: $report has no \"## Pre-review attack\" section, so nothing shows that anyone but the author attacked the change, at $report:1. $fix"
    return 1
  fi
  section="$(awk -v s="$start" 'NR > s && (/^## / || /^Lane-Status:/) { exit } NR > s' < "$report")"
  while IFS= read -r line; do
    case "$line" in
      "Head: "*) seen_head="${line#Head: }" ;;
      "Tried:"*) tried="${line#Tried:}" ;;
      "Proved:"*) proved="${line#Proved:}" ;;
      "Attacker:"*)
        if ! [[ "$line" =~ $PREREVIEW_ATTACKER ]]; then
          RULE_REASON="REPORT-PREREVIEW: \"${line:0:120}\" in the section at $report:$start does not name an agent:<runtime>:<id>. $fix"
          return 1
        fi
        id="${BASH_REMATCH[1]}"
        if [ "$id" = "$author" ] || [ "$id" = "$reviewer" ]; then
          RULE_REASON="REPORT-PREREVIEW: the attacker $id is also the $([ "$id" = "$author" ] && echo author || echo reviewer), and an author's own pass or the reviewer's review is not a pre-review attack, at $report:$start. $fix"
          return 1
        fi
        PREREVIEW_ATTACKERS+="$id"$'\n' ;;
    esac
  done <<< "$section"
  if [ "$seen_head" != "$head" ]; then
    RULE_REASON="REPORT-PREREVIEW: the section at $report:$start names head \"${seen_head:0:40}\", not $head, so the attack did not cover this head. $fix"
    return 1
  fi
  if [ -z "$PREREVIEW_ATTACKERS" ]; then
    RULE_REASON="REPORT-PREREVIEW: the section at $report:$start names no Attacker line. $fix"
    return 1
  fi
  if [ -z "${tried//[[:space:]]/}" ] || [ -z "${proved//[[:space:]]/}" ]; then
    RULE_REASON="REPORT-PREREVIEW: the section at $report:$start has no Tried: or no Proved: text. $fix"
    return 1
  fi
}

prereview_transcript_check() {
  node "$SCRIPT_DIR/lib/transcript.js" "$@"
}

PREREVIEW_TRANSCRIPT_FIX="Fix: record on the machine that ran the attacker, or pass --attacker-transcript <id>=<path> (id as in its Attacker line)."

# prereview_find_transcripts <head> <overrides, one <id>=<path> a line>: after prereview_rule, checks the transcript of
# every attacker. PREREVIEW_ENTRIES holds "<id> <sha256> <bytes> <model>" entries joined by ";".
prereview_find_transcripts() {
  local head="$1" overrides="$2" id runtime path out line sum bytes model
  PREREVIEW_ENTRIES=""
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    case "$PREREVIEW_ATTACKERS" in *"${line%%=*}"$'\n'*) ;; *)
      RULE_REASON="REPORT-PREREVIEW: --attacker-transcript names \"${line%%=*}\", which is no Attacker of the section. $PREREVIEW_TRANSCRIPT_FIX"; return 1 ;; esac
  done <<< "$overrides"
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    runtime="${id#agent:}"; runtime="${runtime%%:*}"
    path=""
    while IFS= read -r line; do [ "${line%%=*}" != "$id" ] || path="${line#*=}"; done <<< "$overrides"
    if [ -z "$path" ] && [ "$runtime" != claude ]; then
      RULE_REASON="REPORT-PREREVIEW: attacker $id ran on $runtime, whose transcripts this tool cannot locate. $PREREVIEW_TRANSCRIPT_FIX"
      return 1
    fi
    if ! out="$(prereview_transcript_check find "${id##*:}" "$head" "$SCRIPT_DIR/prereview-brief.md" ${path:+"$path"} 2>&1)"; then
      RULE_REASON="REPORT-PREREVIEW: the transcript of attacker $id does not prove it got the standard brief: ${out:0:300}. $PREREVIEW_TRANSCRIPT_FIX"
      return 1
    fi
    read -r sum bytes model _ <<< "$out"
    PREREVIEW_ENTRIES+="${PREREVIEW_ENTRIES:+;}$id $sum $bytes $model"
  done <<< "$PREREVIEW_ATTACKERS"
}

# prereview_entries_rule <attackerTranscripts> <required 0|1>: every entry whose transcript is on this machine still
# starts with the bytes recorded. With required, every Attacker of the section (PREREVIEW_ATTACKERS) needs an entry;
# a transcript that is not here only warns (it was recorded on another machine).
prereview_entries_rule() {
  local entries="$1" required="$2" id entry sum bytes model status out
  if [ "$required" = 1 ]; then
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      case ";$entries" in *";$id "*) ;; *)
        RULE_REASON="REPORT-PREREVIEW: the receipt has no attackerTranscripts entry for attacker $id, so nothing shows it got the standard brief. Fix: record the receipt again with dev/build's review-receipt.sh on the machine that ran the attacker."
        return 1 ;; esac
    done <<< "$PREREVIEW_ATTACKERS"
  fi
  [ -n "$entries" ] || return 0
  while IFS= read -r entry; do
    read -r id sum bytes model <<< "$entry"
    if ! [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || ! [[ "$bytes" =~ ^[0-9]+$ ]]; then
      RULE_REASON="REPORT-PREREVIEW: attackerTranscripts entry \"${entry:0:120}\" is not <id> <sha256> <bytes> <model>. Fix: record the receipt again."
      return 1
    fi
    status=0
    out="$(prereview_transcript_check prefix "${id##*:}" "$bytes" "$sum" 2>&1)" || status=$?
    case "$status" in
      0) ;;
      3) printf '%s: warning: no transcript of attacker %s on this machine (recorded elsewhere); not checked\n' "$PROG" "$id" >&2 ;;
      *) RULE_REASON="REPORT-PREREVIEW: attacker $id: ${out:0:300}. Fix: the transcript changed after the receipt; record the receipt again."; return 1 ;;
    esac
  done <<< "${entries//;/$'\n'}"
}

# prereview_receipt_rule <receipt> <section report> <head> <landing>: the check verify-report makes on a stored receipt.
prereview_receipt_rule() {
  local receipt="$1" report="$2" head="$3" landing="$4"
  prereview_applies "$head" || return 0
  prereview_landing_applies "$landing" || return 0
  prereview_rule "$report" "$head" "$(field author "$receipt")" "$(field reviewer "$receipt")" || return 1
  playbook_rule "$report" "" 0 || return 1
  prereview_entries_rule "$(field attackerTranscripts "$receipt")" 0 || return 1
  playbook_entry_rule "$receipt" 0
}

# The lane report names the poteto-mode playbook the author worked from, in a line "Playbook: <absolute path>.md ...".
PLAYBOOK_LINE='^Playbook: (/[^ ]*/playbooks/[A-Za-z0-9._-]+\.md)( .*)?$'
PLAYBOOK_FIX="Fix: add a line \"Playbook: <absolute path of the poteto-mode playbook .md you read> <what you did in each step>\" to the lane report, and read that playbook in the author session (record on the machine that ran it)."

# playbook_rule <report> <author> <local 0|1>: the line only, or with local the file and the author session too. On success PLAYBOOK_PATH holds the path and PLAYBOOK_SHA the sha256 of that file.
playbook_rule() {
  local report="$1" author="$2" local_check="$3" line status=0 out
  PLAYBOOK_PATH=""; PLAYBOOK_SHA=""
  line="$(grep -E '^Playbook:' < "$report" | tail -1 || true)"
  if ! [[ "$line" =~ $PLAYBOOK_LINE ]]; then
    RULE_REASON="REPORT-PLAYBOOK: $report has no line \"Playbook: <absolute path of a playbooks/*.md>\" (found \"${line:0:120}\"), so nothing shows the author followed a playbook. $PLAYBOOK_FIX"
    return 1
  fi
  PLAYBOOK_PATH="${BASH_REMATCH[1]}"
  [ "$local_check" = 1 ] || return 0
  if [ ! -f "$PLAYBOOK_PATH" ]; then
    RULE_REASON="REPORT-PLAYBOOK: the playbook $PLAYBOOK_PATH named in $report is not a file on this machine. $PLAYBOOK_FIX"
    return 1
  fi
  PLAYBOOK_SHA="$(sha256_of "$PLAYBOOK_PATH")"
  case "$author" in agent:claude:*)
    out="$(prereview_transcript_check read-file "${author##*:}" "$PLAYBOOK_PATH" 2>&1)" || status=$?
    if [ "$status" -ne 0 ]; then
      RULE_REASON="REPORT-PLAYBOOK: the main session transcript of author $author ${out:+says: ${out:0:200}}${out:-is not on this machine}, so nothing shows it read $PLAYBOOK_PATH. $PLAYBOOK_FIX"
      return 1
    fi ;;
  esac
}

# playbook_entry_rule <receipt> <required 0|1>: the receipt's "playbook" field is "<path> <sha256>". The file and the
# author's session transcript are checked only where they are present on this machine.
playbook_entry_rule() {
  local receipt="$1" required="$2" value path sum author status=0 out
  value="$(field playbook "$receipt")"
  if [ -z "$value" ]; then
    [ "$required" = 1 ] || return 0
    RULE_REASON="REPORT-PLAYBOOK: the receipt has no playbook entry. $PLAYBOOK_FIX"
    return 1
  fi
  path="${value% *}"; sum="${value##* }"
  if ! [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || [ "$path" = "$value" ]; then
    RULE_REASON="REPORT-PLAYBOOK: the playbook entry \"${value:0:160}\" is not <path> <sha256>. Fix: record the receipt again."
    return 1
  fi
  if [ -f "$path" ] && [ "$(sha256_of "$path")" != "$sum" ]; then
    RULE_REASON="REPORT-PLAYBOOK: $path no longer has the sha256 the receipt recorded, so the playbook changed after the review. Fix: record the receipt again."
    return 1
  fi
  author="$(field author "$receipt")"
  case "$author" in agent:claude:*)
    out="$(prereview_transcript_check read-file "${author##*:}" "$path" 2>&1)" || status=$?
    case "$status" in
      0|3) ;;
      *) RULE_REASON="REPORT-PLAYBOOK: author $author never read $path: ${out:0:200}. $PLAYBOOK_FIX"; return 1 ;;
    esac ;;
  esac
}

# prereview-brief --head <sha>: the first prompt of a pre-review attacker. The digest line and the brief text are what
# lib/transcript.js looks for in its transcript.
cmd_prereview_brief() {
  [ $# -eq 2 ] && [ "$1" = --head ] || fail "prereview-brief needs --head <sha>"
  local tip brief="$SCRIPT_DIR/prereview-brief.md" verdict="$SCRIPT_DIR/attack-verdict.md" integ fork=""
  tip="$(resolve_commit "$2")"
  printf 'prereview-brief: %s\n\n' "$(sha256_of "$brief")"
  cat < "$brief"
  printf '\nHead: %s\n' "$tip"
  # The attack block: what an attack receipt needs from the attacker (attack-verdict.md), and the range the tool rates.
  # It needs the place where the lane left dev/build, so a clone with no local dev/build prints none.
  integ="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}' || true)"
  [ -z "$integ" ] || fork="$(git merge-base "$integ" "$tip" 2>/dev/null || true)"
  [ -n "$fork" ] || return 0
  printf '\nattack-verdict: %s\nRange: %s..%s\n\n' "$(sha256_of "$verdict")" "$fork" "$tip"
  cat < "$verdict"
}
