#!/usr/bin/env bash
# Sourced by review-receipt.sh: who may review, and what a report has to say before a receipt counts.
# Each rule returns 1 and sets RULE_REASON. Uses is_ancestor from the caller.

# Receipts whose head landed on dev/build before these rules existed keep verifying as they were recorded. The pin is
# a commit, not a missing field, so a new receipt cannot opt out by leaving a field empty.
HARDENED_SINCE=62706b85d4ac6b3f98f628bec67bd05cb2ce1f7e
landed_before_hardening() {
  git cat-file -e "$HARDENED_SINCE^{commit}" 2>/dev/null && is_ancestor "$1" "$HARDENED_SINCE"
}

RULE_REASON=""
IDENTITY_FORMS='agent:<runtime>:<id> (the id the runtime gave the reviewing session, for example agent:claude:<the 32-hex or dashed UUID session id of a separate Claude Code session>, agent:pi:<PI_SESSION_ID of a separate pi session>, agent:prime-agent:<RLM_SESSION_ID of a separate prime-agent session> or agent:codex:<thread id>) or human:<name>'

valid_identity() {
  [[ "$1" =~ ^agent:[a-z0-9][a-z0-9._-]*:[A-Za-z0-9][A-Za-z0-9._-]{5,}$ ]] || [[ "$1" =~ ^human:[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

recorder_is_agent() {
  [ -n "${AI_AGENT:-}${CLAUDECODE:-}${CLAUDE_CODE_SESSION_ID:-}${CODEX_THREAD_ID:-}${CODEX_SANDBOX:-}${OPENCODE:-}${CURSOR_AGENT:-}${GEMINI_CLI:-}${RLM_SESSION_ID:-}${PI_CODING_AGENT:-}${PI_SESSION_ID:-}" ]
}

recorder_identity() {
  local agent="${AI_AGENT:-}" session="${CLAUDE_CODE_SESSION_ID:-${CODEX_THREAD_ID:-}}"
  if [ -n "${RLM_SESSION_ID:-}" ]; then agent="prime-agent"; session="$RLM_SESSION_ID"
  elif [ -n "${PI_SESSION_ID:-}${PI_CODING_AGENT:-}" ]; then agent="pi"; session="${PI_SESSION_ID:-}"; fi
  if recorder_is_agent; then printf '%s/%s' "${agent:-agent}" "${session:-unknown}"; else printf 'terminal'; fi
}

# An independent review names two different parties, each bound to a runtime id or to a person.
identity_rule() {
  local reviewer="$1" author="$2"
  if ! valid_identity "$reviewer"; then
    RULE_REASON="REVIEWER-ID: the reviewer \"$reviewer\" is free text, so nothing ties the review to a session other than the author's. Fix: pass --reviewer as $IDENTITY_FORMS."
    return 1
  fi
  if [ -z "$author" ]; then
    RULE_REASON="REVIEWER-ID: the receipt does not say who wrote the change, so the reviewer cannot be shown to be someone else. Fix: add --author as $IDENTITY_FORMS."
    return 1
  fi
  if ! valid_identity "$author"; then
    RULE_REASON="REVIEWER-ID: the author \"$author\" is free text. Fix: pass --author as $IDENTITY_FORMS."
    return 1
  fi
  if [ "$reviewer" = "$author" ]; then
    RULE_REASON="REVIEWER-ID: reviewer and author are both $reviewer, and an author cannot approve their own change. Fix: have a different session or a person review it, and record that reviewer's id."
    return 1
  fi
  return 0
}

# A Claude Code agent (subagent) id is "a" plus 16 hex, for example a79153c6dbc062ad7. A subagent runs inside the
# session that spawned it, so a receipt naming one records that session reviewing its own work, not a separate session.
# A Claude Code session id is a 32-hex or an 8-4-4-4-12 dashed UUID. Only a runtime whose session ids we can recognize
# is held to this shape; a codex or test id keeps the identity_rule shape alone.
# A pi or prime-agent session id is a dashed UUID (a UUIDv7 in practice). A prime-agent child also has a handle id
# "sub-" plus hex (rlm_child_id) that names the spawn, not the session, so it is refused as a subagent handle.
CLAUDE_SUBAGENT_ID='^[aA][0-9a-fA-F]{16}$'
DASHED_UUID='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
PRIME_AGENT_HANDLE='^sub-[0-9a-fA-F]+$'
CLAUDE_SESSION_ID='^([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}|[0-9a-fA-F]{32})$'
reviewer_session_rule() {
  local reviewer="$1" runtime id
  case "$reviewer" in agent:*) ;; *) return 0 ;; esac
  runtime="${reviewer#agent:}"; runtime="${runtime%%:*}"
  id="${reviewer##*:}"
  case "$runtime" in
    claude|claude-code) ;;
    pi|prime-agent)
      local env_var=PI_SESSION_ID
      [ "$runtime" = prime-agent ] && env_var=RLM_SESSION_ID
      if [[ "$runtime" = prime-agent && "$id" =~ $PRIME_AGENT_HANDLE ]]; then
        RULE_REASON="REVIEWER-ID: the reviewer \"$reviewer\" is a prime-agent subagent handle (rlm_child_id), not a session id; the handle names a spawn, not the session that reviewed. Fix: pass --reviewer agent:prime-agent:<the child's session id>, which is RLM_SESSION_ID in that session or the session_id of rlm.list_subagents()."
        return 1
      fi
      if ! [[ "$id" =~ $DASHED_UUID ]]; then
        RULE_REASON="REVIEWER-ID: the reviewer \"$reviewer\" is not a $runtime session id; expected an 8-4-4-4-12 dashed UUID. Fix: pass --reviewer agent:$runtime:<the value of $env_var in the reviewing session>."
        return 1
      fi
      return 0 ;;
    *) return 0 ;;
  esac
  if [[ "$id" =~ $CLAUDE_SUBAGENT_ID ]]; then
    RULE_REASON="REVIEWER-ID: the reviewer \"$reviewer\" is a Claude Code subagent id, not an independent session; it runs inside the session that spawned it, so its review is not separate. Fix: pass --reviewer agent:claude:<the 32-hex or dashed UUID session id of a separate Claude Code session>, or a pi / prime-agent / codex reviewer."
    return 1
  fi
  if ! [[ "$id" =~ $CLAUDE_SESSION_ID ]]; then
    RULE_REASON="REVIEWER-ID: the reviewer \"$reviewer\" is not a Claude Code session id; expected a 32-hex or 8-4-4-4-12 dashed UUID, and a subagent id (\"a\" plus 16 hex) is not an independent session. Fix: pass --reviewer agent:claude:<the session id of a separate Claude Code session>, or a pi / prime-agent / codex reviewer."
    return 1
  fi
  return 0
}

names_commit() {
  local report="$1" sha="$2" token
  while IFS= read -r token; do
    case "$sha" in "$token"*) return 0 ;; esac
  done < <(grep -aoE '[0-9a-f]{7,64}' < "$report" | sort -u)
  return 1
}

# The "Unproven" and "Out of scope" lists of a report. Prints "unproven <line>: <text>" for the first non-empty Unproven
# entry and "no-reason <line>: <text>" for the first Out of scope entry with no reason. Entries such as "none" or "없음"
# are empty. A reason follows the item on the same line after " — ", " – ", " -- ", ": " or " because ". A bullet never
# opens the Out of scope list, so a bullet inside an Unproven list that starts with "out of scope" stays an Unproven entry.
report_list_problems() {
  LC_ALL=C awk '
    function clean(s) { gsub(/[*_`]/, "", s); gsub(/^[ \t>#-]*([0-9]+[.)])?[ \t]*/, "", s); gsub(/[ \t.:]+$/, "", s); return s }
    function empty(s) {
      s = tolower(clean(s))
      return s == "" || s == "none" || s == "(none)" || s == "nothing" || s == "n/a" || s == "0" || s == "empty" || s == "(empty)" || s == "없음" || s == "-"
    }
    function reasoned(s) { return clean(s) ~ /[^ \t][ \t]*(—|–|[ \t]--[ \t]|:[ \t]|[ \t]because[ \t])[ \t]*[^ \t]/ }
    function entry(s) {
      if (empty(s)) return
      if (list == "u" && !u) { print "unproven " NR ": " line; u = 1 }
      if (list == "o" && !o && !reasoned(s)) { print "no-reason " NR ": " line; o = 1 }
    }
    {
      line = $0; low = tolower(line); section = ""; bullet = line ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/
      if (low ~ /^[ \t>#*_-]*unproven/ && low !~ /^[ \t>#*_-]*unproven[a-z]/) section = "u"
      if (!bullet && low ~ /^[ \t>#*_-]*out[ -]of[ -]scope/ && low !~ /^[ \t>#*_-]*out[ -]of[ -]scope[a-z]/) section = "o"
      if (section != "") {
        list = section; rest = line
        if (index(rest, ":") > 0) { sub(/^[^:]*:/, "", rest) } else { rest = "" }
        entry(rest); next
      }
      if (list == "") next
      if (line ~ /^[ \t]*$/) next
      if (line ~ /^#/ || !bullet) { list = ""; next }
      entry(line)
    }' < "$1"
}

# report_rule <report> <head sha> <verdict> [<reviewer id>]
report_rule() {
  local report="$1" head_sha="$2" verdict="$3" reviewer="${4:-}" hit problems
  if ! names_commit "$report" "$head_sha"; then
    RULE_REASON="REPORT-HEAD: the report does not name the commit it covers (${head_sha:0:12}), so it may describe other code, at $report:1. Fix: review that exact commit and write a line \"Reviewed head: $head_sha\" in the report."
    return 1
  fi
  if [ -n "$reviewer" ] && ! grep -qaF -- "$reviewer" < "$report"; then
    RULE_REASON="REVIEWER-ID: the report does not name its reviewer ($reviewer), so the receipt and the report cannot be matched, at $report:1. Fix: the reviewer writes a line \"Reviewer: $reviewer\" in the report."
    return 1
  fi
  [ "$verdict" = "APPROVE" ] || return 0
  hit="$(grep -naiE '\(filled\)|<(verdict|APPROVE ?\| ?REQUEST_CHANGES)>|^[ #*>_-]*(verdict|recommendation|판정)[ *_]*:[ *_]*(TBD|TODO|\?+|\.\.\.)?[ *_]*$' < "$report" | sed -n 1p || true)"
  if [ -n "$hit" ]; then
    RULE_REASON="REPORT-PLACEHOLDER: the verdict in the report is a template placeholder, not a decision, at $report:${hit%%:*}. Fix: the reviewer replaces that line with the real verdict."
    return 1
  fi
  problems="$(report_list_problems "$report")"
  hit="$(printf '%s\n' "$problems" | sed -n 's/^unproven //p')"
  if [ -n "$hit" ]; then
    RULE_REASON="REPORT-UNPROVEN: the report approves but still lists something unproven (${hit#*: }) at $report:${hit%%:*}. Fix: prove that item and empty the list (write \"Unproven: none\"); if the item is outside this change or not needed to trust it, move it under an \"Out of scope:\" line of its own (not a bullet) as \"- <item> — <reason>\"; or record the verdict REQUEST_CHANGES."
    return 1
  fi
  hit="$(printf '%s\n' "$problems" | sed -n 's/^no-reason //p')"
  if [ -n "$hit" ]; then
    RULE_REASON="REPORT-OUT-OF-SCOPE: an \"Out of scope\" item gives no reason (${hit#*: }) at $report:${hit%%:*}. Fix: write the reason on the same line, as \"- <item> — <reason>\" (why it is outside this change or not needed to trust it; \" -- \", \": \" or \" because \" also work), or prove the item and remove it."
    return 1
  fi
  return 0
}

# A lane report is UTF-8 text with tabs and LF line ends only. A NUL, a CR or any other control byte can hide a line
# from the line reader, so it is refused, and so is a byte sequence that is not UTF-8.
lane_report_text_rule() {
  local path="$1" head="$2" bad
  bad="$(LC_ALL=C od -An -tu1 -v 2>/dev/null < "$path" | LC_ALL=C awk '
    function stop(why) { print line + 1 ":" why; done = 1 }
    { for (i = 1; i <= NF && !done; i++) { b = $i + 0
        if (need) { if (b < lo || b > hi) stop("a byte sequence that is not UTF-8"); need--; lo = 128; hi = 191; continue }
        if (b == 10) { line++; continue }
        if (b == 9 || (b >= 32 && b < 127)) continue
        if (b < 32 || b == 127) { stop(sprintf("the control byte 0x%02X", b)); continue }
        if (b >= 194 && b <= 223) { need = 1; lo = 128; hi = 191; continue }
        if (b >= 224 && b <= 239) { need = 2; lo = b == 224 ? 160 : 128; hi = b == 237 ? 159 : 191; continue }
        if (b >= 240 && b <= 244) { need = 3; lo = b == 240 ? 144 : 128; hi = b == 244 ? 143 : 191; continue }
        stop("a byte sequence that is not UTF-8") } }
    END { if (!done && need) print line + 1 ":a byte sequence that is not UTF-8" }')"
  [ -z "$bad" ] && return 0
  RULE_REASON="LANE-STATUS: $path holds ${bad#*:}, which can hide a line from the receipt, at $path:${bad%%:*}. Fix: save the lane report as UTF-8 text with LF line ends and no control byte other than tab, ending with \"Lane-Status: DONE-VERIFIED head=$head executed=<N>\"."
  return 1
}

# Receipts recorded before the Lane-Status line have no laneStatus, and neither does a receipt an old copy of
# review-receipt.sh writes. Only the receipts frozen in legacy-receipts.txt (file name and sha256) keep the old check:
# DONE-VERIFIED anywhere in the lane report and an executed count above 0. A frozen receipt counts only when its head
# is in the history of the list's freeze-pin, the dev/build tip at the freeze: history keeps its old check, a head still
# in flight records again. On success LANE_COUNT holds the count.
legacy_lane_report_rule() {
  local receipt="$1" lane="$2" list="${SCRIPT_DIR:-.}/legacy-receipts.txt" sum pin head
  sum="$( { sha256sum < "$receipt" 2>/dev/null || shasum -a 256 < "$receipt"; } | cut -d' ' -f1)"
  if ! grep -qxF "$(basename "$receipt") $sum" 2>/dev/null < "$list"; then
    RULE_REASON="RECEIPT-LEGACY: $receipt has no laneStatus and is not in $list (the receipts recorded before the Lane-Status line, frozen with their sha256), so an old copy of review-receipt.sh may have written it, at $receipt:1. Fix: record again with the current script; the lane report must end with \"Lane-Status: DONE-VERIFIED head=<sha> executed=<N>\"."
    return 1
  fi
  pin="$(sed -n 's/^freeze-pin \([0-9a-f]\{40\}\)$/\1/p' < "$list" | sed -n 1p)"
  head="$(sed -n 's/.*"headSha": *"\([0-9a-f]*\)".*/\1/p' < "$receipt" | sed -n 1p)"
  if [ -z "$pin" ] || [ -z "$head" ] || ! git cat-file -e "$pin^{commit}" 2>/dev/null || ! is_ancestor "$head" "$pin"; then
    RULE_REASON="RECEIPT-LEGACY: $receipt names head ${head:-none}, which was not in dev/build at the freeze (freeze-pin ${pin:-missing} in $list), so it keeps no old lane report check, at $receipt:1. Fix: record again with the current script; the lane report must end with \"Lane-Status: DONE-VERIFIED head=<sha> executed=<N>\" (when the freeze-pin commit is missing in this clone, fetch it from the clone that froze the list)."
    return 1
  fi
  [ -z "$lane" ] && return 0
  RULE_REASON="$lane has no DONE-VERIFIED section; the lane has not reported its proof"
  grep -qa 'DONE-VERIFIED' < "$lane" || return 1
  LANE_COUNT="$(grep -aoE 'Test run with [1-9][0-9]* tests?|Executed [1-9][0-9]* tests?' < "$lane" | sed -n 1p)"
  RULE_REASON="$lane has no 'Test run with N tests' or 'Executed N tests' line with N>0; a green claim without a count proves nothing"
  [ -n "$LANE_COUNT" ]
}
# The lane report proves the lane through its last non-empty line, and only that line. It must be exactly
#   Lane-Status: DONE-VERIFIED head=<the 40-character head sha> executed=<N>
# with N > 0. No markdown is parsed: a fence, a quote, a comment, a later round or any other
# last line is refused. On success LANE_EXECUTED holds N.
LANE_STATUS_LINE='^Lane-Status: DONE-VERIFIED head=([0-9a-f]{40}) executed=([1-9][0-9]*)$'
lane_status_line_rule() {
  local path="$1" head="$2" last line text fix
  LANE_EXECUTED=""
  lane_report_text_rule "$path" "$head" || return 1
  fix="Fix: when every check passed, end the lane report with this line and nothing after it: \"Lane-Status: DONE-VERIFIED head=$head executed=<N>\" (N: the tests this round ran, above 0)."
  last="$(awk '/[^[:space:]]/ { n = NR; s = $0 } END { if (n) print n ":" s }' < "$path")"
  if [ -z "$last" ]; then
    RULE_REASON="LANE-STATUS: $path has no lines, so the lane has not reported its proof, at $path:1. $fix"
    return 1
  fi
  line="${last%%:*}"
  text="${last#*:}"
  if ! [[ "$text" =~ $LANE_STATUS_LINE ]]; then
    RULE_REASON="LANE-STATUS: the last line of $path is \"${text:0:160}\", not the lane status line, at $path:$line. $fix"
    return 1
  fi
  if [ "${BASH_REMATCH[1]}" != "$head" ]; then
    RULE_REASON="LANE-STATUS: the lane status line of $path names head ${BASH_REMATCH[1]}, not the reviewed head $head, at $path:$line. $fix"
    return 1
  fi
  LANE_EXECUTED="${BASH_REMATCH[2]}"
}
