#!/usr/bin/env bash

merged_heads_into() {
  local var_name="$1"
  local -a heads=()
  local sha
  if git rev-parse --verify --quiet MERGE_HEAD >/dev/null; then
    # One line per merged head; git rev-parse MERGE_HEAD reads only the first.
    while IFS= read -r sha || [ -n "$sha" ]; do [ -z "$sha" ] || heads+=("$sha"); done <"$(git rev-parse --git-path MERGE_HEAD)"
  else
    # git writes no MERGE_HEAD before pre-merge-commit; it exports GITHEAD_<sha>=<ref> instead.
    while IFS= read -r sha; do heads+=("$sha"); done \
      < <(env | sed -n 's/^GITHEAD_\([0-9a-f]\{40,64\}\)=.*/\1/p')
  fi
  [ "${#heads[@]}" -gt 0 ] || { eval "$var_name=()"; return 0; }
  eval "$var_name=(\"\${heads[@]}\")"
}

cmd_verify_report() {
  local -a targets=()
  if [ $# -gt 0 ]; then
    targets=("$1")
  else
    merged_heads_into targets
    [ "${#targets[@]}" -gt 0 ] || fail "verify-report: pass a commit, or run it during a merge (MERGE_HEAD/GITHEAD_* are missing)"
  fi
  local rev rev_sha
  for rev in "${targets[@]}"; do
    if [ $# -gt 0 ]; then
      cmd_verify_report_one "$rev"
    else
      cmd_verify_report_one "$rev" "$(git merge-base HEAD "$rev")"
    fi
  done
}

# Sets LANDED_LANE and LANDED_FIRST for a merge on dev/build that lands a lane head; both are empty for any other commit.
landed_lane_head() {
  local parent_list first_parent merged_parent own_paths
  LANDED_LANE=""
  LANDED_FIRST=""
  parent_list="$(git rev-list --parents -n 1 "$1" | cut -d' ' -f2-)"
  [ "$(printf '%s' "$parent_list" | wc -w | tr -d ' ')" = "2" ] || return 0
  first_parent="${parent_list%% *}"
  merged_parent="${parent_list#* }"
  if on_integration_line "$first_parent" && ! is_ancestor "$merged_parent" "$first_parent"; then
    own_paths="$(merge_own_paths "$1")" || exit 1
    if [ -z "$own_paths" ]; then
      LANDED_LANE="$merged_parent"
      LANDED_FIRST="$first_parent"
    fi
  fi
}

names_a_receipt() { [ -f "$RECEIPTS_DIR/$1.json" ] || [ -f "$RECEIPTS_DIR/$1.self.json" ]; }

cmd_verify_report_one() {
  local rev="${1:-HEAD}" landing_from="${2:-}" landing_to="${3:-}" rev_sha file
  rev_sha="$(resolve_commit "$rev")"
  local covering="" self_fail=""
  for file in "$RECEIPTS_DIR"/*.json; do
    [ -f "$file" ] || continue
    ! is_self_receipt "$file" || continue
    receipt_named "$file" "$rev_sha" || continue
    if [ "$(field headSha "$file")" = "$rev_sha" ] && [ "$(field verdict "$file")" = "APPROVE" ]; then covering="$file"; break; fi
  done
  [ -z "$covering" ] || [[ "$(field baseSha "$covering")" =~ $FULL_SHA ]] || fail "malformed receipt: $covering (baseSha must be a full commit SHA, as record writes it)"
  if [ -z "$covering" ]; then
    for file in "$RECEIPTS_DIR"/*.json; do
      [ -f "$file" ] || continue
      is_self_receipt "$file" || continue
      receipt_named "$file" "$rev_sha" || continue
      { [ "$(field headSha "$file")" = "$rev_sha" ] && [ "$(field verdict "$file")" = "APPROVE" ]; } || continue
      [[ "$(field baseSha "$file")" =~ $FULL_SHA ]] || fail "malformed receipt: $file (baseSha must be a full commit SHA, as record writes it)"
      [ -z "$(independent_rejection "$rev_sha")" ] || continue
      if self_eligible "${landing_from:-$(field baseSha "$file")}" "${landing_to:-$rev_sha}"; then covering="$file"; break; fi
      self_fail="${self_fail:-$SELF_REASON}"
    done
  fi
  if chain_reports_for "$rev_sha" "$landing_from" "$landing_to" "$covering"; then return; fi
  [ -n "$covering" ] || [ -z "$self_fail" ] || fail "$self_fail"
  if [ -z "$covering" ]; then
    landed_lane_head "$rev_sha"
    if [ -n "$LANDED_LANE" ]; then
      printf '%s: %s is a merge on dev/build; checking the report of its merged parent %s\n' \
        "$PROG" "${rev_sha:0:12}" "${LANDED_LANE:0:12}"
      cmd_verify_report_one "$LANDED_LANE" "$LANDED_FIRST" "$rev_sha"
      return
    fi
  fi
  [ -n "$covering" ] || fail "no APPROVE receipt names $rev_sha, so its report cannot be checked"
  receipt_reports "$covering" "$rev_sha"
}

receipt_reports() {
  local covering="$1" rev_sha="$2" report_path report_file scope lane_head
  merge_scope_rule "$covering" "$rev_sha" || fail "$SCOPE_REASON"
  scope="$RECEIPT_SCOPE"
  lane_head="$MERGE_FIRST"
  report_path="$(field reportPath "$covering")"
  stored_report "$covering" reportSha256 "$report_path" "" review || fail "$RULE_REASON"
  report_file="$STORED_FILE"
  if [ "$(wc -l <"$report_file")" -lt 5 ]; then
    fail "$report_path is under five lines; a review that short cannot name what it read"
  fi
  grep -qaE 'APPROVE|approve|APPROVED' < "$report_file" \
    || fail "$report_path carries no approval line; the receipt says APPROVE but the report does not"
  local lane_path lane_file="" legacy=0
  lane_path="$(field laneReportPath "$covering")"
  if [ -n "$lane_path" ]; then
    stored_report "$covering" laneReportSha256 "$lane_path" "lane report " lane || fail "$RULE_REASON"
    lane_file="$STORED_FILE"
  fi
  ! landed_before_hardening "$rev_sha" || legacy=1
  if [ "$legacy" -eq 0 ]; then
    if is_self_receipt "$covering"; then
      report_rule "$report_file" "$rev_sha" APPROVE || fail "$RULE_REASON"
    else
      identity_rule "$(field reviewer "$covering")" "$(field author "$covering")" || fail "$RULE_REASON (receipt $covering; record it again)"
      report_rule "$report_file" "$rev_sha" APPROVE "$(field reviewer "$covering")" || fail "$RULE_REASON"
    fi
  fi
  if is_self_receipt "$covering"; then
    :
  elif [ -z "$lane_path" ] && [ "$legacy" -eq 1 ]; then
    legacy_lane_report_rule "$covering" "" || fail "$RULE_REASON"
    printf '%s: warning: %s has no laneReportPath; the lane evidence is unverified (legacy receipt)\n' \
      "$PROG" "$covering" >&2
  elif [ -z "$lane_path" ]; then
    fail "LANE-REPORT: $covering names no lane report, so nothing shows the tests ran. Fix: record the receipt again with --evidence <lane report>."
  else
    if [ -n "$(field laneStatus "$covering")" ]; then
      lane_status_line_rule "$lane_file" "$(field headSha "$covering")" || fail "$RULE_REASON"
      printf '%s: lane report %s carries DONE-VERIFIED: executed=%s\n' "$PROG" "$lane_path" "$LANE_EXECUTED"
    else
      legacy_lane_report_rule "$covering" "$lane_file" || fail "$RULE_REASON"
      printf '%s: lane report %s carries DONE-VERIFIED: %s\n' "$PROG" "$lane_path" "$LANE_COUNT"
    fi
  fi
  printf '%s: review report %s covers %s\n' "$PROG" "$report_path" "$rev_sha"
  [ "$scope" != merge ] || cmd_verify_report_one "$lane_head"
}
