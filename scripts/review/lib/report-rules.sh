#!/usr/bin/env bash
# Sourced by review-receipt.sh: who may review, and what a report has to say before a receipt counts.
# Each rule returns 1 and sets RULE_REASON. Uses is_ancestor, field and is_self_receipt from the caller.

# Of the grandfathered receipts below, those whose head landed on dev/build before HARDENED_SINCE keep only the loose
# approve and DONE-VERIFIED greps; the others also get the reviewer and report rules.
HARDENED_SINCE=62706b85d4ac6b3f98f628bec67bd05cb2ce1f7e

# record writes this as the receipt's "format", and such a receipt gets every rule. A receipt without the field was
# written by the tool before the line rules; it counts only when it is one of the receipts that existed when they
# landed, listed by file name and sha256 in GRANDFATHERED_RECEIPTS. Any other receipt without the field, or with any
# other value, is refused, so neither the old tool nor a hand-made receipt can skip a rule by leaving a field out.
RECEIPT_FORMAT=2
GRANDFATHERED_RECEIPTS="$SCRIPT_DIR/grandfathered-receipts.txt"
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
      line = $0; sub(/\r$/, "", line); low = tolower(line); head = ""; bullet = line ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/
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

# Shared by the line rules below: a report line without its CR and a leading BOM. A fenced block (``` or ~~~) is quoted
# text, such as a sample line or an example, so read_line skips it: it can neither accept a report nor refuse one. A
# line indented by four spaces or a tab that is not a list item may be a code block or a list continuation, so it sets
# quoted: it cannot accept a report, but a line there that says something else still refuses it.
REPORT_LINE_AWK='
  function read_line() {
    line = $0; sub(/\r$/, "", line); if (NR == 1) sub(/^\357\273\277/, "", line)
    if (line ~ /^[ \t]*(```|~~~)/) { fence = !fence; return 0 }
    if (fence) return 0
    quoted = line ~ /^(    |\t)/ && line !~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/
    return 1
  }
  function bare(s) { gsub(/[*_`]/, "", s); sub(/^[ \t>#|+-]*/, "", s); sub(/^[0-9]+[.)][ \t]*/, "", s); return s }
'

# A lane report's status line: a status label, then DONE-VERIFIED, apart from Markdown marks, list numbering and table
# bars. The label is "Status" or "상태", optionally after "Lane"/"레인" and before a note in parentheses, followed by
# ":", "—", "–" or "|". After the word a labelled line may go on with ". " and one plain note: "Head <sha>", "헤드 <sha>",
# "Executed N tests" or a date (YYYY-MM-DD), as in "Status: DONE-VERIFIED. Head 522cd415.". Any other note is refused,
# because a free note can say the opposite of the word in any language. The word has to be
# written whole (marks inside it do not count). A report appends a round at a time, so the last labelled line outside a
# fence is the lane's status and earlier ones are history. An indented labelled line never accepts but still refuses
# when nothing comes after it. Only a report with no labelled line at all may be accepted by a bare DONE-VERIFIED line
# ("## DONE-VERIFIED", "**DONE-VERIFIED**"). Prints "<line>: <text>" of the refusing line, or "1: " if none; fails when
# the file cannot be read.
lane_status_problem() {
  LC_ALL=C awk "$REPORT_LINE_AWK"'
    function plain_note(v) {
      return v ~ /^DONE-VERIFIED\. ((Head|헤드) [0-9a-f]{7,40}|Executed [1-9][0-9]* tests?|[0-9]{4}-[0-9]{2}-[0-9]{2})$/
    }
    {
      if (!read_line()) next
      v = bare(line); sub(/[ \t.|]+$/, "", v); labelled = 0
      if (match(tolower(v), /^((lane|레인)[ \t]+)?(status|상태)[ \t]*(\([^)]*\))?[ \t]*(:|—|–|\|)/)) {
        labelled = 1; v = substr(v, RLENGTH + 1); sub(/^[ \t]*/, "", v)
      }
      good = index(line, "DONE-VERIFIED") > 0 && (v == "DONE-VERIFIED" || (labelled && plain_note(v)))
      if (labelled && !quoted) { seen = 1; status = good ? "" : NR ": " line }
      else if (labelled && !good) { seen = 1; status = NR ": " line }
      else if (!labelled && good && !quoted) bare_ok = 1
    }
    END { if (seen) { if (status != "") print status } else if (!bare_ok) print "1: " }' "$1"
}

lane_status_rule() {
  local lane="$1" hit
  if ! hit="$(lane_status_problem "$lane" 2>/dev/null)"; then
    RULE_REASON="LANE-STATUS: cannot read the lane report $lane, so nothing shows the lane is DONE-VERIFIED, at $lane:1. Fix: make the file readable (or point the receipt at the right file) and run the command again."
    return 1
  fi
  [ -n "$hit" ] || return 0
  if [ -n "${hit#*: }" ]; then
    RULE_REASON="LANE-STATUS: the lane report's last status line is not DONE-VERIFIED (${hit#*: }) at $lane:${hit%%:*}. Fix: finish the lane until every test passes and write the line \"Status: DONE-VERIFIED\" below every other status line (only \"Head <sha>\", \"Executed N tests\" or a date may follow after \". \", as in \"Status: DONE-VERIFIED. Head <sha>.\"; put any other note on a line of its own); until then the lane is not done and cannot be approved. If that line is not the lane's status, reword it so it does not start with a status label."
  else
    RULE_REASON="LANE-STATUS: the lane report has no status line that reads DONE-VERIFIED at $lane:1. Fix: when every test passed, write the line \"Status: DONE-VERIFIED\" below every other status line (a word inside a sentence, a table cell, a code block or \"NOT DONE-VERIFIED\" does not count)."
  fi
  return 1
}

# A report's verdict: every line outside a fence labelled "Verdict", "Recommendation" or "판정" (after Markdown marks and
# list numbering) must approve, and at least one must. Approving is APPROVE or APPROVED, upper case, alone or followed by
# a note in parentheses or after " — ", " – " or " - ". Prints "<line>: <text>" of the first line that does not approve,
# or "1: " if no line approves; fails when the file cannot be read.
verdict_problem() {
  LC_ALL=C awk "$REPORT_LINE_AWK"'
    {
      if (!read_line()) next
      v = bare(line)
      if (!match(tolower(v), /^(verdict|recommendation|판정)[ \t]*:/)) next
      v = substr(v, RLENGTH + 1); sub(/^[ \t]*/, "", v); sub(/[ \t.]+$/, "", v)
      approving = v ~ /^APPROVED?$/ || v ~ /^APPROVED?([ \t]*\(|[ \t]+(—|–|-)[ \t])/
      if (approving && !quoted) ok = 1
      else if (!approving && !bad) bad = NR ": " line
    }
    END { if (bad) print bad; else if (!ok) print "1: " }' "$1"
}

verdict_rule() {
  local report="$1" hit
  if ! hit="$(verdict_problem "$report" 2>/dev/null)"; then
    RULE_REASON="REPORT-VERDICT: cannot read the report $report, at $report:1. Fix: make the file readable and run the command again."
    return 1
  fi
  [ -n "$hit" ] || return 0
  if [ -n "${hit#*: }" ]; then
    RULE_REASON="REPORT-VERDICT: the receipt says APPROVE but a verdict line in the report does not (${hit#*: }) at $report:${hit%%:*}. Fix: every \"Verdict:\", \"Recommendation:\" or \"판정:\" line has to read APPROVE (a note may follow in parentheses or after \" — \"); write advice for one finding without that label, or record the verdict REQUEST_CHANGES."
  else
    RULE_REASON="REPORT-VERDICT: the report has no verdict line that approves, so the receipt says APPROVE but the report did not, at $report:1. Fix: write the decision on a line of its own, as \"Verdict: APPROVE\" (or record the verdict REQUEST_CHANGES); \"approve\" inside a sentence or a code block does not count."
  fi
  return 1
}

# report_rule <report> <head sha> <verdict> [<reviewer id>]: the head, reviewer, placeholder and Unproven rules. The
# verdict line rule is the caller's, because a receipt without a format predates it.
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

# receipt_tier <receipt> <rev sha>: sets RECEIPT_TIER to the rules the receipt verifies under. "lines" (every rule) when
# its format is RECEIPT_FORMAT. A receipt without a format field must be grandfathered by name and digest: "legacy" when
# its head landed before HARDENED_SINCE, else "report" (the reviewer and report rules, without the line rules). Any
# other receipt fails with RULE_REASON. Uses field from the caller.
receipt_tier() {
  local receipt="$1" name digest
  RECEIPT_TIER=""
  if grep -qaE '"format"[[:space:]]*:' "$receipt"; then
    if [ "$(field format "$receipt")" = "$RECEIPT_FORMAT" ]; then RECEIPT_TIER=lines; return 0; fi
    RULE_REASON="RECEIPT-FORMAT: $receipt has a format other than \"$RECEIPT_FORMAT\", which no record wrote, at $receipt:1. Fix: record the receipt again with scripts/review/review-receipt.sh record; a receipt is never written by hand."
    return 1
  fi
  name="$(basename "$receipt" .json)"
  digest="$(shasum -a 256 <"$receipt" | cut -d' ' -f1)"
  if ! grep -qxF -- "$name $digest" "$GRANDFATHERED_RECEIPTS" 2>/dev/null; then
    RULE_REASON="RECEIPT-FORMAT: $receipt has no \"format\" and is not one of the receipts recorded before the line rules (scripts/review/grandfathered-receipts.txt), so it was written by an old copy of the tool or by hand, at $receipt:1. Fix: merge dev/build into the lane so it has the current scripts/review, then record the receipt again with scripts/review/review-receipt.sh record (the list is closed and is not extended)."
    return 1
  fi
  if landed_before_hardening "$2"; then RECEIPT_TIER=legacy; else RECEIPT_TIER=report; fi
}

# receipt_report_rule <receipt> <rev sha> <report> <tier>: the review report checks verify-report makes for an APPROVE
# receipt under its tier. Uses field and is_self_receipt from the caller.
receipt_report_rule() {
  local receipt="$1" rev_sha="$2" report="$3" tier="$4"
  if [ "$tier" != lines ] && ! grep -qaE 'APPROVE|approve|APPROVED' "$report"; then
    RULE_REASON="$report carries no approval line; the receipt says APPROVE but the report does not"
    return 1
  fi
  [ "$tier" != legacy ] || return 0
  if is_self_receipt "$receipt"; then
    report_rule "$report" "$rev_sha" APPROVE || return 1
    [ "$tier" = lines ] || return 0
    verdict_rule "$report" && lane_status_rule "$report"
    return
  fi
  if ! identity_rule "$(field reviewer "$receipt")" "$(field author "$receipt")"; then
    RULE_REASON="$RULE_REASON (receipt $receipt; record it again)"
    return 1
  fi
  report_rule "$report" "$rev_sha" APPROVE "$(field reviewer "$receipt")" || return 1
  [ "$tier" != lines ] || verdict_rule "$report"
}
