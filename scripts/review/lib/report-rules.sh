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

# Shared by the line rules below: a report line without its CR and a leading BOM, and the label grammar. A fenced
# block (``` or ~~~) and a line indented by four spaces or a tab that is not a list item set quoted: such a line may be
# a sample, a code block or a list continuation, so it cannot accept a report, but a line there that says something
# else still refuses it. A fence that is never closed refuses the report at the line that opened it, because it would
# hide every line after it. A label may follow up to three words ("Final status:", "Round 2 status:") and a note in
# parentheses, and ends with ":", "—", "–", "|" or " - ". Only the plain forms accept: "Status"/"상태" (optionally after
# "Lane"/"레인", with a note in parentheses) before ":", "—", "–" or "|", and "Verdict:", "Recommendation:" or "판정:".
# Words in front can negate a label as a note after it can ("Previous status:", "Draft verdict:"), so the wider forms
# only refuse.
REPORT_LINE_AWK='
  BEGIN {
    WORD = "[^ \t\"|]+"
    SEP = "[ \t]*(\\([^)]*\\))?[ \t]*(:|—|–|\\||[ \t]-[ \t])"
    LEAD = "^(" WORD "[ \t]+){0,3}"
    STATUS_LEAD = LEAD "([a-z0-9]+-)?(status|상태)"
    ACCEPTING_STATUS = "^((lane|레인)[ \t]+)?(status|상태)[ \t]*(\\([^)]*\\))?[ \t]*(:|—|–|\\|)"
    ACCEPTING_VERDICT = "^(verdict|recommendation|판정)[ \t]*:"
    VERDICT_LABEL = LEAD "(verdict|판정)" SEP
    DECISION_LABEL = LEAD "(verdict|decision|recommendation|판정|결정)" SEP
  }
  function read_line() {
    line = $0; sub(/\r$/, "", line); if (NR == 1) sub(/^\357\273\277/, "", line)
    if (line ~ /^[ \t]*(```|~~~)/) { if (!fence) fence_at = NR ": " line; fence = !fence; return 0 }
    quoted = fence || (line ~ /^(    |\t)/ && line !~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/)
    return 1
  }
  function bare(s) { gsub(/[*_`]/, "", s); sub(/^[ \t>#|+-]*/, "", s); sub(/^[0-9]+[.)][ \t]*/, "", s); return s }
'

# A lane report's status. A status line is a status label (see REPORT_LINE_AWK: "Status", "상태", "Lane status",
# "Final status", "Status (lane)" and so on), or "Status" directly followed by NOT, then the value. It reads done when
# the value is DONE-VERIFIED, apart from Markdown marks, list numbering and table bars, optionally followed by ". " and
# one plain note: "Head <sha>", "헤드 <sha>", "Executed N tests" or a date (YYYY-MM-DD). Any other note is refused,
# because a free note can say the opposite of the word in any language. The word has to be written whole.
# The status that counts is the last round: the section under the last "# Round N" or "## Round N" heading outside a
# fence, or the whole report when it has no such heading. Every status line in that section must read done, and one
# that is not quoted and has a plain label must; a bare DONE-VERIFIED line ("## DONE-VERIFIED") counts only in a section with no status line.
# Earlier rounds and the text above the first round heading (a handoff summary) are history and are not read, so a
# failing round 1 does not block an honest report. Only a round heading starts a section: a "## Q-11" appended below a
# report without round headings stays in its one section. An author who appends a false "## Round N" with a done
# status is lying in the report itself; the independent review catches that, not this rule. Prints
# "<kind> <line>: <text>" for the refusal (kind: fence, line, missing; missing has no text); prints nothing when
# the report is done; fails when the file cannot be read.
lane_status_problem() {
  LC_ALL=C awk "$REPORT_LINE_AWK"'
    function plain_note(v) {
      return v ~ /^DONE-VERIFIED\. ((Head|헤드) [0-9a-f]{7,40}|Executed [1-9][0-9]* tests?|[0-9]{4}-[0-9]{2}-[0-9]{2})$/
    }
    function open_section(at) { section_at = at; section_bad = ""; section_ok = 0; section_labelled = 0; section_bare = 0 }
    BEGIN { open_section(1) }
    {
      if (!read_line()) next
      if (!quoted && line ~ /^#{1,2}[ \t]+[Rr][Oo][Uu][Nn][Dd][ \t]+[0-9]+([^0-9A-Za-z]|$)/) { rounds++; open_section(NR); next }
      v = bare(line); sub(/[ \t.|]+$/, "", v); low = tolower(v); labelled = 0
      accepting = low ~ ACCEPTING_STATUS
      if (match(low, STATUS_LEAD SEP)) { labelled = 1; v = substr(v, RLENGTH + 1); sub(/^[ \t]*/, "", v) }
      else if (low ~ (STATUS_LEAD "[ \t]+not([^a-z]|$)")) { labelled = 1; match(low, STATUS_LEAD "[ \t]+"); v = substr(v, RLENGTH + 1) }
      word = index(line, "DONE-VERIFIED") > 0
      good = word && (v == "DONE-VERIFIED" || (labelled && plain_note(v)))
      if (labelled) {
        section_labelled = 1
        if (!good) { if (section_bad == "") section_bad = NR ": " line }
        else if (!quoted && accepting) section_ok = 1
      } else if (good && !quoted) section_bare = 1
    }
    END {
      if (fence) print "fence " fence_at
      else if (section_bad != "") print "line " section_bad
      else if (!section_ok && (section_labelled || !section_bare)) print "missing " section_at ": "
    }' "$1"
}

# The text above the first round heading is not read (see lane_status_problem), so a summary there that still says NOT
# DONE or BLOCKED passes silently. Prints "<line>: <text>" for its first status line that does not read done, so the
# person merging sees it; nothing for a report without round headings or with a done or no summary.
lane_preamble_problem() {
  local lane="$1" first hit
  first="$(LC_ALL=C awk "$REPORT_LINE_AWK"'
    { if (!read_line()) next
      if (!quoted && line ~ /^#{1,2}[ \t]+[Rr][Oo][Uu][Nn][Dd][ \t]+[0-9]+([^0-9A-Za-z]|$)/) { print NR; exit } }' "$lane")" || return 0
  [ -n "$first" ] && [ "$first" -gt 1 ] || return 0
  hit="$(head -n "$((first - 1))" "$lane" | lane_status_problem /dev/stdin 2>/dev/null)" || return 0
  case "$hit" in "line "*) printf '%s\n' "${hit#line }" ;; esac
}

lane_status_rule() {
  local lane="$1" hit kind at text
  if ! hit="$(lane_status_problem "$lane" 2>/dev/null)"; then
    RULE_REASON="LANE-STATUS: cannot read the lane report $lane, so nothing shows the lane is DONE-VERIFIED, at $lane:1. Fix: make the file readable (or point the receipt at the right file) and run the command again."
    return 1
  fi
  if [ -z "$hit" ]; then
    hit="$(lane_preamble_problem "$lane")"
    [ -z "$hit" ] || printf 'review-receipt: warning: the summary above the first round heading is not done (%s) at %s:%s. Only the last round counts, so this report passes; check that the summary is history and not the lane'"'"'s current state.\n' \
      "${hit#*: }" "$lane" "${hit%%:*}" >&2
    return 0
  fi
  kind="${hit%% *}"; hit="${hit#* }"; at="${hit%%:*}"; text="${hit#*: }"
  case "$kind" in
    fence) RULE_REASON="LANE-STATUS: a code fence opened here is never closed ($text), so the lines after it cannot be read, at $lane:$at. Fix: close the fence with a matching line." ;;
    line) RULE_REASON="LANE-STATUS: a status line in the lane report's last round is not DONE-VERIFIED ($text) at $lane:$at. Fix: finish the lane until every test passes; every status line under the last \"# Round N\" or \"## Round N\" heading (the whole report when it has none) must read \"Status: DONE-VERIFIED\" (only \"Head <sha>\", \"Executed N tests\" or a date may follow after \". \", as in \"Status: DONE-VERIFIED. Head <sha>.\"; put any other note on a line of its own). Status lines of earlier rounds stay under their own round headings. If that line is not the lane's status, reword it so it does not start with a status label." ;;
    *) RULE_REASON="LANE-STATUS: the lane report has no status line that reads DONE-VERIFIED in its last round (the whole report when it has no round heading), at $lane:$at. Fix: when every test passed, write the line \"Status: DONE-VERIFIED\" under the last \"# Round N\" or \"## Round N\" heading (in the report itself when it has no round heading); a status in an earlier round, a word inside a sentence, a code block or \"NOT DONE-VERIFIED\" does not count." ;;
  esac
  return 1
}

# A report's verdict: every line labelled as a verdict ("Verdict", "판정", with up to three words before it, as in
# "Final verdict:" or "Verdict (round 1) —") or "Recommendation" must approve, and at least
# one that is not quoted and has a plain label ("Verdict:", "Recommendation:", "판정:") must. Approving is APPROVE or APPROVED, upper case, with nothing after it: a note can make the
# word conditional ("APPROVE (once B1 is fixed)"). A line labelled as a decision or recommendation with words before it
# refuses when it says REQUEST_CHANGES. Prints "<kind> <line>: <text>" (kind: fence, line, missing) or nothing; fails
# when the file cannot be read.
verdict_problem() {
  LC_ALL=C awk "$REPORT_LINE_AWK"'
    {
      if (!read_line()) next
      v = bare(line); low = tolower(v)
      if (match(low, VERDICT_LABEL) || match(low, "^recommendation" SEP)) {
        v = substr(v, RLENGTH + 1); sub(/^[ \t]*/, "", v); sub(/[ \t.]+$/, "", v)
        approving = v ~ /^APPROVED?$/
        if (approving && !quoted && low ~ ACCEPTING_VERDICT) ok = 1
        else if (!approving && !bad) bad = NR ": " line
      } else if (match(low, DECISION_LABEL) && substr(low, RLENGTH + 1) ~ /request[ ]?changes/ && !bad) bad = NR ": " line
    }
    END {
      if (fence) print "fence " fence_at
      else if (bad) print "line " bad
      else if (!ok) print "missing 1: "
    }' "$1"
}

verdict_rule() {
  local report="$1" hit kind at text
  if ! hit="$(verdict_problem "$report" 2>/dev/null)"; then
    RULE_REASON="REPORT-VERDICT: cannot read the report $report, at $report:1. Fix: make the file readable and run the command again."
    return 1
  fi
  [ -n "$hit" ] || return 0
  kind="${hit%% *}"; hit="${hit#* }"; at="${hit%%:*}"; text="${hit#*: }"
  case "$kind" in
    fence) RULE_REASON="REPORT-VERDICT: a code fence opened here is never closed ($text), so the lines after it cannot be read, at $report:$at. Fix: close the fence with a matching line." ;;
    line) RULE_REASON="REPORT-VERDICT: the receipt says APPROVE but a verdict line in the report does not ($text) at $report:$at. Fix: every verdict line (\"Verdict:\", \"Final verdict:\", \"Recommendation:\", \"판정:\" and the like) has to read exactly APPROVE, with no note after it; write advice for one finding without that label, or record the verdict REQUEST_CHANGES." ;;
    *) RULE_REASON="REPORT-VERDICT: the report has no verdict line that approves, so the receipt says APPROVE but the report did not, at $report:1. Fix: write the decision on a line of its own, as \"Verdict: APPROVE\" (or record the verdict REQUEST_CHANGES); \"approve\" inside a sentence or a code block does not count." ;;
  esac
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

# receipt_evidence_rule <receipt>: the receipt's format, its review report and its lane report, as every gate that lets
# a landing through on that receipt judges them (verify-report for a merge commit, verify --reports for each landing
# check-review-receipts.sh sees). Returns 1 with RULE_REASON. The head is the receipt's own, which its reports name.
# Uses field, is_self_receipt and PROG from the caller.
receipt_evidence_rule() {
  local covering="$1" head_sha report_path lane_path tier lane_count
  head_sha="$(field headSha "$covering")"
  report_path="$(field reportPath "$covering")"
  if [ ! -f "$report_path" ]; then
    RULE_REASON="the receipt $covering names $report_path but that file does not exist; the review evidence is gone"
    return 1
  fi
  if [ "$(wc -l <"$report_path")" -lt 5 ]; then
    RULE_REASON="$report_path is under five lines; a review that short cannot name what it read"
    return 1
  fi
  lane_path="$(field laneReportPath "$covering")"
  receipt_tier "$covering" "$head_sha" || return 1
  tier="$RECEIPT_TIER"
  receipt_report_rule "$covering" "$head_sha" "$report_path" "$tier" || return 1
  if is_self_receipt "$covering"; then
    if [ -n "$lane_path" ] && [ ! -f "$lane_path" ]; then
      RULE_REASON="the receipt names lane report $lane_path but that file does not exist; the lane evidence is gone"
      return 1
    fi
  elif [ -z "$lane_path" ] && [ "$tier" = legacy ]; then
    printf '%s: warning: %s has no laneReportPath; the lane evidence is unverified (legacy receipt)\n' \
      "$PROG" "$covering" >&2
  elif [ -z "$lane_path" ]; then
    RULE_REASON="LANE-REPORT: $covering names no lane report, so nothing shows the tests ran. Fix: record the receipt again with --evidence <lane report>."
    return 1
  else
    if [ ! -f "$lane_path" ]; then
      RULE_REASON="the receipt names lane report $lane_path but that file does not exist; the lane evidence is gone"
      return 1
    fi
    if [ "$tier" != lines ]; then
      if ! grep -qa 'DONE-VERIFIED' "$lane_path"; then
        RULE_REASON="$lane_path has no DONE-VERIFIED section; the lane has not reported its proof"
        return 1
      fi
    else
      lane_status_rule "$lane_path" || return 1
    fi
    if ! lane_count="$(grep -aoE 'Test run with [1-9][0-9]* tests?|Executed [1-9][0-9]* tests?' "$lane_path" | tail -n 1)" || [ -z "$lane_count" ]; then
      RULE_REASON="$lane_path has no 'Test run with N tests' or 'Executed N tests' line with N>0; a green claim without a count proves nothing"
      return 1
    fi
    printf '%s: lane report %s carries DONE-VERIFIED: %s\n' "$PROG" "$lane_path" "$lane_count"
  fi
  printf '%s: review report %s covers %s\n' "$PROG" "$report_path" "$head_sha"
}
