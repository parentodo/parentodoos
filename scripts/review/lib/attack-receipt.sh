# shellcheck shell=bash
# Sourced by review-receipt.sh: the attack receipt (record --kind attack). When the tier tool rates a landing T0, T1 or
# T2, the report of the pre-review attacker is the review. The review is the attacker's closing message, which the tool
# lifts from its transcript, so the author hands in no review text. The receipt keeps a proof extract of the transcript
# (its first prompt and its closing entry) as a store copy, so every clone checks the same proof. Uses fail, field,
# judge_at, head_rejection, the report store and the rules of the other lib files from the caller.

ATTACK_FIX="Fix: attack again with a fresh subagent whose prompt is the output of 'review-receipt.sh prereview-brief --head <head>' and nothing else, send it no message while it runs, and record again; or get an independent review."

# attack_verdict_rule <closing message copy> <head> <verdict>: the last non-empty line is the verdict line for this
# head. An APPROVE is read only in the closing block of attack-verdict.md, from the last line that starts with
# "Attacked head:" to the end. That line names this head and the block holds one Proved line, "Proved: none" (any letter
# case, one period or spaces after it). After it the block holds, at the start of a line and in this order, one
# "Unproven:" line, one "Out of scope:" line and the verdict line, and besides them only blank lines and bullets under
# the two list lines. report_rule reads the lists and stops a list at a line that is no bullet, so such a line is
# refused here: a doubt on a plain line would otherwise pass as no doubt. A Proved line above the block is no verdict.
PROVED_NONE='^Proved:[[:space:]]*[Nn][Oo][Nn][Ee][.]?[[:space:]]*$'
LIST_BULLET='^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]'
attack_verdict_rule() {
  local copy="$1" head="$2" verdict="$3" last line lines=() i start=-1 proved=-1 count=0 at=1 problem="" end=0 seen=0
  local -a want=("Unproven:" "Out of scope:")
  last="$(awk '/[^[:space:]]/ { s = $0 } END { print s }' < "$copy")"
  if [ "$last" != "Attack-Verdict: $verdict head=$head" ]; then
    RULE_REASON="ATTACK-VERDICT: the attacker's closing message ends with \"${last:0:120}\", not \"Attack-Verdict: $verdict head=$head\", so the attacker did not give this verdict on this head, at $copy:1. $ATTACK_FIX"
    return 1
  fi
  [ "$verdict" = APPROVE ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do lines+=("$line"); done < "$copy"
  for ((i = ${#lines[@]} - 1; i >= 0; i--)); do
    [[ "${lines[i]}" =~ ^[[:space:]]*"Attacked head:" ]] && { start=$i; at=$((i + 1)); break; }
  done
  for ((i = ${#lines[@]} - 1; i >= 0; i--)); do [[ "${lines[i]}" =~ [^[:space:]] ]] && { end=$i; break; }; done
  if [ "$start" -lt 0 ]; then
    problem="has no line that starts with \"Attacked head:\", so it has no closing block"
  elif [ "${lines[start]}" != "Attacked head: $head" ]; then
    problem="starts its closing block with \"${lines[start]:0:120}\", not \"Attacked head: $head\""
  else
    for ((i = start; i < ${#lines[@]}; i++)); do
      [[ "${lines[i]}" =~ ^[[:space:]]*"Proved:" ]] && { proved=$i; at=$((i + 1)); count=$((count + 1)); }
    done
    if [ "$count" -ne 1 ]; then
      problem="holds $count Proved lines in its closing block, not one"
    elif ! [[ "${lines[proved]}" =~ $PROVED_NONE ]]; then
      problem="has \"${lines[proved]:0:120}\" in its closing block, not \"Proved: none\""
    else
      for ((i = proved + 1; i < end; i++)); do
        line="${lines[i]}"
        [[ "$line" =~ [^[:space:]] ]] || continue
        if [ "$seen" -lt 2 ] && [[ "$line" == "${want[seen]}"* ]]; then seen=$((seen + 1)); continue; fi
        if [ "$seen" -gt 0 ] && [[ "$line" =~ $LIST_BULLET ]]; then continue; fi
        at=$((i + 1))
        problem="has the line \"${line:0:120}\" after \"Proved: none\" in its closing block, which is not the next of the Unproven line and the Out of scope line and not a \"- \" item under one of them"
        break
      done
      [ -n "$problem" ] || [ "$seen" -eq 2 ] || problem="has no \"${want[seen]}\" line after \"Proved: none\" in its closing block"
    fi
  fi
  if [ -n "$problem" ]; then
    RULE_REASON="ATTACK-PROVED: the attacker's closing message approves but $problem, at $copy:$at. Fix: if it proved a defect, fix it and attack the new head; otherwise attack again so that the message ends with the six lines of attack-verdict.md, each at the start of its line, with every Unproven or Out of scope item on its list line or as a \"- \" item under it; or record the verdict REQUEST_CHANGES."
    return 1
  fi
}

# attack_brief_at <base> <dir>: writes prereview-brief.md and attack-verdict.md as the tool at <base> has them into
# <dir>. The attacker's prompt is the output of prereview-brief there (the floor keeps a lane from changing either file
# in its range), and history fixes that copy, so a later edit on dev/build does not turn an older receipt red.
attack_brief_at() {
  local base="$1" dir="$2" name
  for name in prereview-brief.md attack-verdict.md; do
    [[ "$base" =~ ^[0-9a-f]{40}$ ]] && git show "$base:scripts/review/$name" > "$dir/$name" 2>/dev/null && continue
    RULE_REASON="ATTACK-JUDGE: the tool at ${base:0:12} cannot judge an attack receipt, because this clone has no scripts/review/$name at that commit to check the attacker's prompt against. Fix: fetch dev/build if the commit is missing; otherwise merge dev/build into the lane so that its base holds the attack judge, or get an independent review."
    return 1
  done
}

# attack_receipt_rule <receipt> <closing message copy> <lane report copy|""> <proof extract|"">: everything an attack
# receipt has to show, at record, at import and at every verify. No legacy pin is consulted: the kind is newer than
# all of them, so every entry is required.
attack_receipt_rule() {
  local receipt="$1" review="$2" lane="$3" proof="$4" head verdict author attacker out base brief status=0
  head="$(field headSha "$receipt")"; verdict="$(field verdict "$receipt")"
  author="$(field author "$receipt")"; attacker="$(field attacker "$receipt")"
  case "$attacker" in agent:claude:*) ;; *)
    RULE_REASON="ATTACK-RUNTIME: the attacker \"$attacker\" is no agent:claude:<agent id>, and only a Claude Code subagent leaves a transcript this tool can check. Fix: run the attacker as a Claude Code subagent, or get an independent review."
    return 1 ;;
  esac
  identity_rule "$attacker" "$author" || return 1
  lane_report_text_rule "$review" "$head" || return 1
  attack_verdict_rule "$review" "$head" "$verdict" || return 1
  report_rule "$review" "$head" "$verdict" || return 1
  PREREVIEW_ATTACKERS="$attacker"$'\n'
  if [ "$verdict" = APPROVE ]; then
    if [ -z "$lane" ]; then
      RULE_REASON="LANE-REPORT: $receipt names no lane report, so nothing shows the tests ran. Fix: record the receipt again with --evidence <lane report>."
      return 1
    fi
    lane_status_line_rule "$lane" "$head" || return 1
    if [ "$(field laneStatus "$receipt")" != "Lane-Status: DONE-VERIFIED head=$head executed=$LANE_EXECUTED" ]; then
      RULE_REASON="LANE-STATUS: $receipt has a laneStatus that its lane report copy does not end with, at $receipt:1. Fix: record the receipt again."
      return 1
    fi
    prereview_rule "$lane" "$head" "$author" "" || return 1
    if [ "$PREREVIEW_ATTACKERS" != "$attacker"$'\n' ]; then
      RULE_REASON="ATTACK-ATTACKERS: the Pre-review attack section of the lane report must hold one Attacker line, the attacker of this receipt ($attacker), because one closing message carries the verdict; it names: $(tr '\n' ' ' <<< "$PREREVIEW_ATTACKERS"). Fix: name that one attacker in the section, or get an independent review."
      return 1
    fi
    playbook_rule "$lane" "" 0 || return 1
    playbook_entry_rule "$receipt" 1 || return 1
  fi
  prereview_entries_rule "$(field attackerTranscripts "$receipt")" 1 || return 1
  if [ -z "$proof" ]; then
    RULE_REASON="ATTACK-PROOF: $receipt has no attackProofSha256, so nothing shows what the attacker was asked and what it answered, at $receipt:1. $ATTACK_FIX"
    return 1
  fi
  base="$(field baseSha "$receipt")"
  brief="$(mktemp -d)"
  attack_brief_at "$base" "$brief" || { rm -rf "$brief"; return 1; }
  out="$(prereview_transcript_check check-proof "$proof" "${attacker##*:}" "$head" "$base..$head" "$brief/prereview-brief.md" "$brief/attack-verdict.md" "$review" 2>&1)" || status=$?
  rm -rf "$brief"
  if [ "$status" -ne 0 ]; then
    RULE_REASON="ATTACK-PROOF: ${out:0:300}. $ATTACK_FIX"
    return 1
  fi
}

# attack_stored_rule <receipt>: attack_receipt_rule on the copies in the receipt store. A hash the receipt does not
# name is refused here, so no receipt of this kind reads a report from its path. ATTACK_PROOF_SHA holds the proof hash.
attack_stored_rule() {
  local receipt="$1" key review lane="" proof=""
  ATTACK_PROOF_SHA="$(field attackProofSha256 "$receipt")"
  for key in reportSha256 laneReportSha256 attackProofSha256; do
    if [ -z "$(field "$key" "$receipt")" ]; then
      [ "$key" = reportSha256 ] || continue
      RULE_REASON="REPORT-COPY: $receipt has no reportSha256, so nothing shows what the attacker wrote, at $receipt:1. Fix: record the receipt again."
      return 1
    fi
    stored_report "$receipt" "$key" "$(field reportPath "$receipt")" "" review || return 1
    case "$key" in reportSha256) review="$STORED_FILE" ;; laneReportSha256) lane="$STORED_FILE" ;; *) proof="$STORED_FILE" ;; esac
  done
  attack_receipt_rule "$receipt" "$review" "$lane" "$proof"
}

# record --kind attack, after cmd_record has resolved the range.
record_attack() {
  local base_sha="$1" head_sha="$2" author="$3" attacker="$4" verdict="$5" evidence="$6"
  local integ fork out="$RECEIPTS_DIR/$head_sha$(receipt_suffix attack)" rejected tmp work transcript lane_status="" playbook="" note=""
  [ -n "$author" ] && [ -n "$attacker" ] || fail "ATTACK-ID: an attack receipt needs --author <id> and --attacker agent:claude:<agent id of the attacker subagent>."
  case "$attacker" in agent:claude:*) ;; *)
    fail "ATTACK-RUNTIME: the attacker \"$attacker\" is no agent:claude:<agent id>, and only a Claude Code subagent leaves a transcript this tool can check. Fix: run the attacker as a Claude Code subagent, or get an independent review." ;;
  esac
  identity_rule "$attacker" "$author" || fail "$RULE_REASON"
  # The range is the whole lane: a later base would hide the lane's earlier commits from the floor and the tier.
  integ="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}')" \
    || fail "ATTACK-RANGE: there is no local dev/build, so the base of the lane cannot be checked. Fix: git fetch origin dev/build:dev/build, then record with --range \$(scripts/review-receipt.sh range)."
  fork="$(git merge-base "$integ" "$head_sha" || true)"
  [ "$fork" = "$base_sha" ] \
    || fail "ATTACK-RANGE: an attack receipt covers the whole lane, ${fork:-<no common commit>}..$head_sha (from where it left dev/build), not $base_sha..$head_sha. Fix: record with --range \$(scripts/review-receipt.sh range)."
  if [ "$verdict" = APPROVE ]; then
    [ -n "$evidence" ] || fail "LANE-REPORT: an APPROVE receipt needs the lane report that shows the tests ran. Fix: add --evidence <lane report> (its last line is \"Lane-Status: DONE-VERIFIED head=$head_sha executed=<N>\", N above 0)."
    judge_at "$base_sha" "$base_sha" "$head_sha" || fail "$JUDGE_REASON"
    note="; $base_sha..$head_sha is $JUDGE_TIER ($JUDGE_TOKENS) by the tool at ${base_sha:0:12}; each landing is judged again"
    rejected="$(head_rejection "$head_sha" attack)"
    if [ -z "$rejected" ] && [ -f "$out" ] && [ "$(field verdict "$out")" != APPROVE ]; then rejected="$out"; fi
    [ -z "$rejected" ] || fail "ATTACK-REJECTED: $rejected holds the verdict $(field verdict "$rejected") for $head_sha, and an attack APPROVE does not replace a rejection at the same head. Fix: fix what was found, commit, and attack the new head."
    lane_status_line_rule "$evidence" "$head_sha" || fail "$RULE_REASON"
    lane_status="Lane-Status: DONE-VERIFIED head=$head_sha executed=$LANE_EXECUTED"
    playbook_rule "$evidence" "$author" 1 || fail "$RULE_REASON"
    playbook="$PLAYBOOK_PATH $PLAYBOOK_SHA"
  fi
  work="$(mktemp -d)"
  attack_brief_at "$base_sha" "$work" || { rm -rf "$work"; fail "$RULE_REASON"; }
  # prereview-brief and the transcript check of this copy print and match its own brief; the receipt is checked against
  # the base's. When the two differ no attacker prompt can pass both.
  if ! cmp -s "$work/prereview-brief.md" "$SCRIPT_DIR/prereview-brief.md" || ! cmp -s "$work/attack-verdict.md" "$SCRIPT_DIR/attack-verdict.md"; then
    rm -rf "$work"
    fail "ATTACK-BRIEF: this copy of the tool has a prereview-brief.md or attack-verdict.md other than the one at the lane base ${base_sha:0:12}, and an attack receipt is checked against the base's, so no attacker prompt can pass both. Fix: merge dev/build into the lane, then attack the new head with the output of 'review-receipt.sh prereview-brief --head <head>'."
  fi
  PREREVIEW_ATTACKERS="$attacker"$'\n'
  prereview_find_transcripts "$head_sha" "" || { rm -rf "$work"; fail "$RULE_REASON"; }
  if ! transcript="$(prereview_transcript_check attack-proof "${attacker##*:}" "$head_sha" "$base_sha..$head_sha" "$work/prereview-brief.md" "$work/attack-verdict.md" "$work/proof" "$work/closing" 2>&1)"; then
    rm -rf "$work"
    fail "ATTACK-PROOF: ${transcript:0:300}. $ATTACK_FIX"
  fi
  clean_tree_rule "$head_sha" || { rm -rf "$work"; fail "$RULE_REASON"; }
  # The receipt is judged on the files it will name before anything is put in the store.
  tmp="$work/receipt"
  {
    printf '{\n'
    printf '  "baseSha": "%s",\n' "$base_sha"
    printf '  "headSha": "%s",\n' "$head_sha"
    printf '  "range": "%s..%s",\n' "$base_sha" "$head_sha"
    printf '  "author": "%s",\n' "$(json_escape "$author")"
    printf '  "attacker": "%s",\n' "$(json_escape "$attacker")"
    printf '  "recordedBy": "%s",\n' "$(json_escape "$(recorder_identity)")"
    printf '  "kind": "attack",\n'
    printf '  "verdict": "%s",\n' "$verdict"
    printf '  "reportPath": "%s#closing",\n' "$(json_escape "$transcript")"
    printf '  "reportSha256": "%s",\n' "$(sha256_of "$work/closing")"
    if [ -n "$evidence" ]; then
      printf '  "laneReportPath": "%s",\n' "$(json_escape "$evidence")"
      printf '  "laneReportSha256": "%s",\n' "$(sha256_of "$evidence")"
    fi
    [ -z "$lane_status" ] || printf '  "laneStatus": "%s",\n' "$lane_status"
    [ -z "$playbook" ] || printf '  "playbook": "%s",\n' "$(json_escape "$playbook")"
    printf '  "attackerTranscripts": "%s",\n' "$(json_escape "$PREREVIEW_ENTRIES")"
    printf '  "attackProofSha256": "%s",\n' "$(sha256_of "$work/proof")"
    printf '  "recordedAt": "%s"\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '}\n'
  } >"$tmp"
  attack_receipt_rule "$tmp" "$work/closing" "$evidence" "$work/proof" || { rm -rf "$work"; fail "$RULE_REASON"; }
  mkdir -p "$RECEIPTS_DIR"
  store_report "$work/closing"
  [ -z "$evidence" ] || store_report "$evidence"
  store_report "$work/proof"
  cat < "$tmp" > "$out.tmp.$$"
  rm -rf "$work"
  mv "$out.tmp.$$" "$out"
  printf '%s: recorded attack %s receipt for %s (%s)%s\n' "$PROG" "$verdict" "$head_sha" "$out" "$note"
}
