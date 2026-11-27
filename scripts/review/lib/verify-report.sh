#!/usr/bin/env bash
# Sourced by review-receipt.sh: verify-report, the check of the review and lane reports behind an APPROVE receipt.
# Reads each report through stored_report (lib/report-store.sh). Uses fail, field, resolve_commit, receipts_at,
# receipt_kind, receipt_admits, on_integration_line, merge_own_paths, pending_merge, FULL_SHA, PROG, RECEIPTS_DIR and
# the rules of the other lib files from the caller.

merged_heads_into() {
  local var_name="$1"
  local -a heads=()
  local merge_head sha
  if merge_head="$(git rev-parse --verify --quiet MERGE_HEAD)"; then
    heads+=("$merge_head")
  else
    while IFS= read -r sha; do heads+=("$sha"); done \
      < <(env | sed -n 's/^GITHEAD_\([0-9a-f]\{40,64\}\)=.*/\1/p')
  fi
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
  # During a merge on the integration line the landing is HEAD..the commit the index would make, as verify-merge
  # judges it. A lane that merges dev/build into itself lands nothing there; its merged side is checked from the fork.
  local rev head_sha pending=""
  if [ $# -eq 0 ]; then
    head_sha="$(resolve_commit HEAD)"
    ! on_integration_line "$head_sha" || pending="$(pending_merge)" || exit 1
  fi
  for rev in "${targets[@]}"; do
    if [ $# -gt 0 ]; then
      cmd_verify_report_one "$rev"
    elif [ -n "$pending" ]; then
      cmd_verify_report_one "$rev" "$head_sha" "$pending"
    else
      cmd_verify_report_one "$rev" "$(git merge-base HEAD "$rev")"
    fi
  done
}

cmd_verify_report_one() {
  local rev="${1:-HEAD}" landing_from="${2:-}" landing_to="${3:-}" rev_sha file covering="" admit_fail=""
  rev_sha="$(resolve_commit "$rev")"
  # The APPROVE receipts at this head are tried by precedence of kind, and the first one its kind admits on the landing
  # is the one whose reports are checked.
  while IFS= read -r file; do
    [ -z "$covering" ] && [ -n "$file" ] || continue
    { [ "$(field headSha "$file")" = "$rev_sha" ] && [ "$(field verdict "$file")" = "APPROVE" ]; } || continue
    [[ "$(field baseSha "$file")" =~ $FULL_SHA ]] || fail "malformed receipt: $file (baseSha must be a full commit SHA, as record writes it)"
    if receipt_admits "$file" "$landing_from" "${landing_to:-$rev_sha}"; then covering="$file"; continue; fi
    [ -n "$ADMIT_REJECTED" ] || admit_fail="${admit_fail:-$ADMIT_REASON}"
  done <<< "$(receipts_at "$rev_sha")"
  [ -n "$covering" ] || [ -z "$admit_fail" ] || fail "$admit_fail"
  if [ -z "$covering" ]; then
    # A lane merging dev/build often merges a merge commit made there. verify accepts such a merge through the
    # receipt of its merged parent when the merge adds nothing of its own, so the report checked is that receipt's.
    local parent_list first_parent merged_parent own_paths
    parent_list="$(git rev-list --parents -n 1 "$rev_sha" | cut -d' ' -f2-)"
    if [ "$(printf '%s' "$parent_list" | wc -w | tr -d ' ')" = "2" ]; then
      first_parent="${parent_list%% *}"
      merged_parent="${parent_list#* }"
      if on_integration_line "$first_parent" && ! is_ancestor "$merged_parent" "$first_parent"; then
        own_paths="$(merge_own_paths "$rev_sha")" || exit 1
        if [ -z "$own_paths" ]; then
          printf '%s: %s is a merge on dev/build; checking the report of its merged parent %s\n' \
            "$PROG" "${rev_sha:0:12}" "${merged_parent:0:12}"
          cmd_verify_report_one "$merged_parent" "$first_parent" "$rev_sha"
          return
        fi
      fi
    fi
  fi
  [ -n "$covering" ] || fail "no APPROVE receipt names $rev_sha, so its report cannot be checked"
  receipt_reports "$covering" "$rev_sha" "$landing_to"
}

# The review and lane reports behind the APPROVE receipt file covering, whose head is rev_sha, on a landing that ends at
# landing_to (rev_sha when empty).
receipt_reports() {
  local covering="$1" rev_sha="$2" landing_to="${3:-}" report_path report_file kind
  receipt_kind "$covering" || fail "$RULE_REASON"
  kind="$RECEIPT_KIND"
  if [ "$kind" = attack ]; then
    # receipt_admits has judged the landing. The reports are the attacker's closing message and the lane report, by
    # the rules of the kind; no legacy pin applies to it.
    attack_stored_rule "$covering" || fail "$RULE_REASON"
    stored_report "$covering" reportSha256 "$(field reportPath "$covering")" "" review || fail "$RULE_REASON"
    [ "$(wc -l <"$STORED_FILE")" -ge 5 ] || fail "$(field reportPath "$covering") is under five lines; a review that short cannot name what it tried"
    printf '%s: attack review of %s covers %s (closing message, proof %s)\n' "$PROG" "$(field attacker "$covering")" "$rev_sha" "${ATTACK_PROOF_SHA:0:12}"
    return 0
  fi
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
    if [ "$kind" = self ]; then
      report_rule "$report_file" "$rev_sha" APPROVE || fail "$RULE_REASON"
    else
      identity_rule "$(field reviewer "$covering")" "$(field author "$covering")" || fail "$RULE_REASON (receipt $covering; record it again)"
      report_rule "$report_file" "$rev_sha" APPROVE "$(field reviewer "$covering")" || fail "$RULE_REASON"
    fi
  fi
  if [ "$kind" = self ]; then
    prereview_receipt_rule "$covering" "$report_file" "$rev_sha" "${landing_to:-$rev_sha}" || fail "$RULE_REASON"
  elif [ -z "$lane_path" ] && [ "$legacy" -eq 1 ]; then
    legacy_lane_report_rule "$covering" "" || fail "$RULE_REASON"
    printf '%s: warning: %s has no laneReportPath; the lane evidence is unverified (legacy receipt)\n' \
      "$PROG" "$covering" >&2
  elif [ -z "$lane_path" ]; then
    fail "LANE-REPORT: $covering names no lane report, so nothing shows the tests ran. Fix: record the receipt again with --evidence <lane report>."
  else
    if [ -n "$(field laneStatus "$covering")" ]; then
      lane_status_line_rule "$lane_file" "$(field headSha "$covering")" || fail "$RULE_REASON"
      prereview_receipt_rule "$covering" "$lane_file" "$(field headSha "$covering")" "${landing_to:-$rev_sha}" || fail "$RULE_REASON"
      printf '%s: lane report %s carries DONE-VERIFIED: executed=%s\n' "$PROG" "$lane_path" "$LANE_EXECUTED"
    else
      legacy_lane_report_rule "$covering" "$lane_file" || fail "$RULE_REASON"
      printf '%s: lane report %s carries DONE-VERIFIED: %s\n' "$PROG" "$lane_path" "$LANE_COUNT"
    fi
  fi
  printf '%s: review report %s covers %s\n' "$PROG" "$report_path" "$rev_sha"
}
