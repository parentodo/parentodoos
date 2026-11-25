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
IDENTITY_FORMS='agent:<runtime>:<id> (the id the runtime gave that session or subagent, for example agent:claude:<agentId of the Agent tool result> or agent:codex:<thread id>) or human:<name>'

valid_identity() {
  [[ "$1" =~ ^agent:[a-z0-9][a-z0-9._-]*:[A-Za-z0-9][A-Za-z0-9._-]{5,}$ ]] || [[ "$1" =~ ^human:[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

recorder_is_agent() {
  [ -n "${AI_AGENT:-}${CLAUDECODE:-}${CLAUDE_CODE_SESSION_ID:-}${CODEX_THREAD_ID:-}${CODEX_SANDBOX:-}${OPENCODE:-}${CURSOR_AGENT:-}${GEMINI_CLI:-}" ]
}

recorder_identity() {
  local session="${CLAUDE_CODE_SESSION_ID:-${CODEX_THREAD_ID:-}}"
  if recorder_is_agent; then printf '%s/%s' "${AI_AGENT:-agent}" "${session:-unknown}"; else printf 'terminal'; fi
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

names_commit() {
  local report="$1" sha="$2" token
  while IFS= read -r token; do
    case "$sha" in "$token"*) return 0 ;; esac
  done < <(grep -aoE '[0-9a-f]{7,64}' "$report" | sort -u)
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
      line = $0; low = tolower(line); head = ""; bullet = line ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/
      if (low ~ /^[ \t>#*_-]*unproven/ && low !~ /^[ \t>#*_-]*unproven[a-z]/) head = "u"
      if (!bullet && low ~ /^[ \t>#*_-]*out[ -]of[ -]scope/ && low !~ /^[ \t>#*_-]*out[ -]of[ -]scope[a-z]/) head = "o"
      if (head != "") {
        list = head; rest = line
        if (index(rest, ":") > 0) { sub(/^[^:]*:/, "", rest) } else { rest = "" }
        entry(rest); next
      }
      if (list == "") next
      if (line ~ /^[ \t]*$/) next
      if (line ~ /^#/ || !bullet) { list = ""; next }
      entry(line)
    }' "$1"
}

# report_rule <report> <head sha> <verdict> [<reviewer id>]
report_rule() {
  local report="$1" head_sha="$2" verdict="$3" reviewer="${4:-}" hit problems
  if ! names_commit "$report" "$head_sha"; then
    RULE_REASON="REPORT-HEAD: the report does not name the commit it covers (${head_sha:0:12}), so it may describe other code, at $report:1. Fix: review that exact commit and write a line \"Reviewed head: $head_sha\" in the report."
    return 1
  fi
  if [ -n "$reviewer" ] && ! grep -qaF -- "$reviewer" "$report"; then
    RULE_REASON="REVIEWER-ID: the report does not name its reviewer ($reviewer), so the receipt and the report cannot be matched, at $report:1. Fix: the reviewer writes a line \"Reviewer: $reviewer\" in the report."
    return 1
  fi
  [ "$verdict" = "APPROVE" ] || return 0
  hit="$(grep -naiE '\(filled\)|<(verdict|APPROVE ?\| ?REQUEST_CHANGES)>|^[ #*>_-]*(verdict|recommendation|판정)[ *_]*:[ *_]*(TBD|TODO|\?+|\.\.\.)?[ *_]*$' "$report" | head -n 1 || true)"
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

# A lane's status is its last status line: a line labelled "Status:" (any case, "**Status**:" and "Status :" too), or a
# line that holds only a DONE-<WORD> marker (older reports: "DONE-VERIFIED", "## DONE-VERIFIED", "**DONE-UNVERIFIED**").
# A later round replaces an earlier one, and "Status: DONE-UNVERIFIED (not DONE-VERIFIED)" names the word without
# claiming it. Lines inside a code block, a quote or an indented block are still read, so they can hide no later round,
# but a last status line there is an example or a quotation, not the lane's status, and is refused.
LANE_STATUS_PASS='^[[:space:]*#-]*([Ss][Tt][Aa][Tt][Uu][Ss][*[:space:]]*:[*[:space:]]*)?`?DONE-VERIFIED`?([*[:space:]]*$|\.([[:space:]]|$)|[[:space:]]+\()'
lane_status_rule() {
  local path="$1" last hidden line text
  last="$(awk '
    { sub(/\r$/, "") }
    /^[[:space:]]*(```|~~~)/ { fence = !fence; next }
    tolower($0) ~ /^[[:space:]>*#-]*status[*[:space:]]*:/ || /^[[:space:]>*#-]*DONE-[A-Z]+[*[:space:]]*$/ {
      n = NR; s = $0; hidden = fence || /^[[:space:]]*>/ || /^(    |\t)/
    }
    END { if (n) print hidden ":" n ":" s }' "$path")"
  if [ -z "$last" ]; then
    RULE_REASON="LANE-STATUS: $path has no DONE-VERIFIED status line, so the lane has not reported its proof, at $path:1. Fix: when every check passed, end the latest round of the lane report with the line \"Status: DONE-VERIFIED\"."
    return 1
  fi
  hidden="${last%%:*}"
  last="${last#*:}"
  line="${last%%:*}"
  text="${last#*:}"
  if [ "$hidden" != 0 ]; then
    RULE_REASON="LANE-STATUS: the last status line of $path, \"${text:0:160}\", sits inside a code block, a quote or an indented block, so it is not the lane's status, at $path:$line. Fix: end the latest round with a plain \"Status: DONE-VERIFIED\" line outside any code block, quote or indent."
    return 1
  fi
  [[ "$text" =~ $LANE_STATUS_PASS ]] && return 0
  RULE_REASON="LANE-STATUS: the last status line of $path is \"${text:0:160}\", not DONE-VERIFIED, at $path:$line. Fix: finish the proof and append a round that ends with \"Status: DONE-VERIFIED\"; until then the lane does not merge."
  return 1
}
