#!/usr/bin/env bash
# Review receipts: a merge is impossible without an APPROVE receipt.
#
#   record --range <base>..<head> --reviewer <id> --author <id> --verdict <APPROVE|REQUEST_CHANGES> \
#          --report <path> --evidence <lane report> [--allow-non-head]
#   record --self --range <base>..<head> --reviewer <lane> --verdict APPROVE --report <lane report> [--allow-non-head]
#   range [<base branch>]           # prints <merge-base>..<HEAD> as fixed SHAs for --range; default base: dev/build
#   verify [--base <sha> [--range-base <sha>]] [<rev>]  # default rev: HEAD; --range-base: the start of the range rev landed in
#   verify-merge                    # verifies merge-base(HEAD, MERGE_HEAD)..MERGE_HEAD and, on dev/build, HEAD..merge
#   verify-report <rev>             # review report, and lane report when recorded
#   direct-exempt <rev>|--staged    # a direct docs/tests commit (or the staged change) that needs no receipt
#
# An id is agent:<runtime>:<session or agent id> or human:<name>. Reviewer and author differ, an agent session
# cannot record a human review, and the review report names the reviewer id and the head commit. The worktree is
# clean when a receipt is recorded. This makes a forged review visible in the receipt; it cannot make one impossible.
#
# Receipts live in <git-common-dir>/parentodo-review-receipts/<head-sha>.json (kind
# "independent"; a receipt with no kind is a legacy independent one), so every worktree of a
# clone sees them. PARENTODO_REVIEW_RECEIPTS_DIR overrides that location for CI checkouts
# that carry receipts from another job.
# --self records the lane's own review (--reviewer is the lane name, --report its report) as
# <head-sha>.self.json with kind "self". It only counts when every file in the landing range
# is docs or tests and no test was removed or renamed (self_eligible); otherwise an
# independent receipt is required. An independent receipt is always preferred.
set -euo pipefail

PROG=review-receipt

fail() { printf '%s: %s\n' "$PROG" "$1" >&2; exit 1; }

COMMON_DIR="$(git rev-parse --path-format=absolute --git-common-dir)"
RECEIPTS_DIR="${PARENTODO_REVIEW_RECEIPTS_DIR:-$COMMON_DIR/parentodo-review-receipts}"

resolve_commit() {
  local sha
  sha="$(git rev-parse --verify --quiet "$1^{commit}")" || fail "unknown revision: $1"
  printf '%s\n' "$sha"
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPLIT_CHECK="$SCRIPT_DIR/../verify/check-split-equivalence.js"
# shellcheck source=scripts/review/lib/self-eligible.sh
source "$SCRIPT_DIR/lib/self-eligible.sh"
# shellcheck source=scripts/review/lib/covering-candidates.sh
source "$SCRIPT_DIR/lib/covering-candidates.sh"
# shellcheck source=scripts/review/lib/report-rules.sh
source "$SCRIPT_DIR/lib/report-rules.sh"
# shellcheck source=scripts/review/lib/direct-exempt.sh
source "$SCRIPT_DIR/lib/direct-exempt.sh"
# shellcheck source=scripts/review/lib/receipt-chain.sh
source "$SCRIPT_DIR/lib/receipt-chain.sh"
# shellcheck source=scripts/review/lib/merge-shape.sh
source "$SCRIPT_DIR/lib/merge-shape.sh"

is_ancestor() { git merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" < "$2" | sed -n 1p; }

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# Paths where a merge commit holds content that neither parent had: an added or removed line in every parent's column
# (a conflict resolution that only keeps lines from the sides shows none), a binary, or a mode-only change.
merge_own_paths() {
  local parents
  parents="$(git rev-list --parents -n 1 "$1" | wc -w | tr -d ' ')"
  git -c core.quotePath=false diff-tree -p --cc --no-commit-id "$1" | LC_ALL=C n="$((parents - 1))" awk 'BEGIN { n = ENVIRON["n"] + 0 }
    BEGIN { for (i = 0; i < n; i++) { plus = plus "+"; minus = minus "-" } }
    function flush() { if (path != "" && (own || !hunk)) print path }
    /^diff --cc / { flush(); path = substr($0, 11); own = 0; hunk = 0; next }
    /^Binary files .*differ$/ && !hunk { own = 1; next }
    /^@@/ { hunk = 1; next }
    hunk { p = substr($0, 1, n); if (p == plus || p == minus) own = 1 }
    END { flush() }'
}

own_content_message() {
  printf 'a merge on the integration line may not add content of its own, but %s does in:\n%s\nresolve the conflict on the lane (merge dev/build into the lane) and get that receipted' \
    "$1" "$(printf '%s\n' "$2" | sed 's/^/  /')"
}

# An independent receipt at this head that is not APPROVE: a lane may not self-approve past it.
independent_rejection() {
  local file="$RECEIPTS_DIR/$1.json"
  if [ -f "$file" ] && [ "$(field verdict "$file")" != "APPROVE" ]; then printf '%s' "$file"; fi
  return 0
}

is_self_receipt() { [ "$(field kind "$1")" = "self" ]; }

usage() {
  sed -n '2,24p' < "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

cmd_record() {
  local range="" reviewer="" author="" verdict="" report="" evidence="" allow_non_head=0 self=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --range) [ $# -ge 2 ] || fail "--range needs a value"; range="$2"; shift 2 ;;
      --reviewer) [ $# -ge 2 ] || fail "--reviewer needs a value"; reviewer="$2"; shift 2 ;;
      --author) [ $# -ge 2 ] || fail "--author needs a value"; author="$2"; shift 2 ;;
      --verdict) [ $# -ge 2 ] || fail "--verdict needs a value"; verdict="$2"; shift 2 ;;
      --report) [ $# -ge 2 ] || fail "--report needs a value"; report="$2"; shift 2 ;;
      --evidence) [ $# -ge 2 ] || fail "--evidence needs a value"; evidence="$2"; shift 2 ;;
      --allow-non-head) allow_non_head=1; shift ;;
      --self) self=1; shift ;;
      *) fail "unknown argument: $1" ;;
    esac
  done

  [ -n "$range" ] || fail "record needs --range <base>..<head>"
  [ -n "$reviewer" ] || fail "record needs --reviewer <name>"
  [ -n "$verdict" ] || fail "record needs --verdict <APPROVE|REQUEST_CHANGES>"
  [ -n "$report" ] || fail "record needs --report <path>"
  case "$range" in *...*) fail "range must be <base>..<head>, not a three-dot range" ;; esac
  case "$range" in *..*) ;; *) fail "range must be <base>..<head>" ;; esac
  case "$verdict" in APPROVE|REQUEST_CHANGES) ;; *) fail "verdict must be APPROVE or REQUEST_CHANGES" ;; esac
  [ -f "$report" ] || fail "report path does not exist: $report"
  [ -z "$evidence" ] || [ -f "$evidence" ] || fail "evidence path does not exist: $evidence"

  local base head base_sha head_sha
  base="${range%%..*}"
  head="${range#*..}"
  [ -n "$base" ] && [ -n "$head" ] || fail "range must be <base>..<head>"
  base_sha="$(resolve_commit "$base")"
  head_sha="$(resolve_commit "$head")"
  if [ "$allow_non_head" -eq 0 ] && [ "$head_sha" != "$(resolve_commit HEAD)" ]; then
    fail "range head $head_sha is not this worktree's HEAD; pass --allow-non-head to record it anyway"
  fi
  [ -n "$base_sha" ] || fail "could not resolve base $base"
  record_link_rules "$base_sha" "$head_sha" "$self" "$verdict" || fail "$CHAIN_REASON"
  if ! is_ancestor "$base_sha" "$head_sha"; then
    fail "base $base_sha is not an ancestor of head $head_sha: record the range your reviewer actually read, i.e. --range \$(git merge-base <base> HEAD)..HEAD, or merge the base into this worktree first"
  fi

  local kind=independent suffix="" lane_status=""
  if [ "$self" -eq 1 ]; then
    kind=self
    suffix=".self"
    if [ "$verdict" = "APPROVE" ]; then self_eligible "$base_sha" "$head_sha" || fail "$SELF_REASON"; fi
    report_rule "$report" "$head_sha" "$verdict" || fail "$RULE_REASON"
  else
    identity_rule "$reviewer" "$author" || fail "$RULE_REASON"
    case "$reviewer" in human:*)
      ! recorder_is_agent || fail "REVIEWER-ID: an agent session cannot record a review by a person ($reviewer). Fix: the person runs this command in their own terminal, or an agent reviewer is recorded with its own agent:<runtime>:<id>." ;;
    esac
    report_rule "$report" "$head_sha" "$verdict" "$reviewer" || fail "$RULE_REASON"
    if [ "$verdict" = "APPROVE" ] && [ -z "$evidence" ]; then
      fail "LANE-REPORT: an APPROVE receipt needs the lane report that shows the tests ran. Fix: add --evidence <lane report> (its last line is \"Lane-Status: DONE-VERIFIED head=$head_sha executed=<N>\", N above 0)."
    fi
    if [ "$verdict" = "APPROVE" ]; then
      lane_status_line_rule "$evidence" "$head_sha" || fail "$RULE_REASON"
      lane_status="Lane-Status: DONE-VERIFIED head=$head_sha executed=$LANE_EXECUTED"
    fi
  fi

  if [ "$head_sha" = "$(resolve_commit HEAD)" ]; then
    local dirty
    dirty="$(git status --porcelain | sed -n '1,5p')"
    [ -z "$dirty" ] || fail "TREE-DIRTY: this worktree has uncommitted or untracked files, so what was tested is not the commit under review:"$'\n'"$dirty"$'\n'"Fix: commit the finished work (the review then has to cover the new head) or remove the files, and record again."
  fi

  mkdir -p "$RECEIPTS_DIR"
  local out="$RECEIPTS_DIR/$head_sha$suffix.json" tmp
  tmp="$out.tmp.$$"
  {
    printf '{\n'
    printf '  "baseSha": "%s",\n' "$base_sha"
    printf '  "headSha": "%s",\n' "$head_sha"
    printf '  "range": "%s..%s",\n' "$base_sha" "$head_sha"
    printf '  "reviewer": "%s",\n' "$(json_escape "$reviewer")"
    [ -z "$author" ] || printf '  "author": "%s",\n' "$(json_escape "$author")"
    printf '  "recordedBy": "%s",\n' "$(json_escape "$(recorder_identity)")"
    printf '  "kind": "%s",\n' "$kind"
    printf '  "verdict": "%s",\n' "$verdict"
    printf '  "reportPath": "%s",\n' "$(json_escape "$report")"
    [ -z "$evidence" ] || printf '  "laneReportPath": "%s",\n' "$(json_escape "$evidence")"
    [ -z "$lane_status" ] || printf '  "laneStatus": "%s",\n' "$lane_status"
    printf '  "recordedAt": "%s"\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '}\n'
  } >"$tmp"
  mv "$tmp" "$out"
  printf '%s: recorded %s %s receipt for %s (%s)\n' "$PROG" "$kind" "$verdict" "$head_sha" "$out"
}

# verifies that some receipt covers [base_hint..rev]; base_hint defaults to rev's
# own line so the check is "base is an ancestor of rev, rev is inside the receipt".
cmd_verify() {
  local base_hint="" rev="HEAD"
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) [ $# -ge 2 ] || fail "--base needs a value"; base_hint="$2"; shift 2 ;;
      --range-base) [ $# -ge 2 ] || fail "--range-base needs a value"; RANGE_BASE="$(resolve_commit "$2")"; shift 2 ;;
      -*) fail "unknown argument: $1" ;;
      *) rev="$1"; shift ;;
    esac
  done
  [ -z "$RANGE_BASE" ] || [ -n "$base_hint" ] || fail "--range-base needs --base: alone it would widen plain verify"

  local rev_sha base_sha=""
  rev_sha="$(resolve_commit "$rev")"
  if [ -n "$base_hint" ]; then base_sha="$(resolve_commit "$base_hint")"; fi

  local -a found=() receipts=()
  local file
  if [ -d "$RECEIPTS_DIR" ]; then
    while IFS= read -r -d '' file; do found+=("$file"); done \
      < <(find "$RECEIPTS_DIR" -maxdepth 1 -name '*.json' -print0 2>/dev/null)
  fi
  [ "${#found[@]}" -gt 0 ] || fail "no receipt for $rev_sha ($RECEIPTS_DIR has none)"

  # Try the receipts that can cover rev first; only when none does, scan all of them for the exact reason. The full
  # scan alone spawns several processes per receipt, which a range check over hundreds of landings cannot afford.
  local -a candidates=()
  local listed
  # A receipt the fast path cannot parse the way field() does lists nothing, so the full scan judges it.
  listed="$(covering_candidates "$rev_sha" "${found[@]}")" || listed=""
  while IFS= read -r file; do [ -z "$file" ] || candidates+=("$file"); done <<<"$listed"
  if [ "${#candidates[@]}" -gt 0 ] && [ "${#candidates[@]}" -lt "${#found[@]}" ] \
    && ( verify_with "$rev_sha" "$base_sha" "${candidates[@]}" ) 2>/dev/null; then
    return 0
  fi
  verify_with "$rev_sha" "$base_sha" "${found[@]}"
}

verify_with() {
  local rev_sha="$1" base_sha="$2" file
  shift 2
  local -a found=("$@") receipts=()
  # Independent receipts first, so a self receipt is only consulted when none of them applies.
  for file in "${found[@]}"; do if ! is_self_receipt "$file"; then receipts+=("$file"); fi; done
  for file in "${found[@]}"; do if is_self_receipt "$file"; then receipts+=("$file"); fi; done

  local r_base r_head r_verdict base_fail="" cover_fail="" verdict_fail="" self_fail="" own_fail="" rejected="" line_fail=0 CHAIN_REASON="" CHAIN_LANDING_FAIL="" chain_tried=""
  # A line or pull merge changes nothing of its own, so the receipt of its merged side covers it. A lane merge needs
  # its own receipt.
  local parent_list first_parent merged_parent own_paths shape=lane
  parent_list="$(git rev-list --parents -n 1 "$rev_sha" 2>/dev/null | cut -d' ' -f2-)"
  if [ "$(printf '%s' "$parent_list" | wc -w | tr -d ' ')" = "2" ]; then
    first_parent="$(printf '%s' "$parent_list" | cut -d' ' -f1)"
    merged_parent="$(printf '%s' "$parent_list" | cut -d' ' -f2)"
    shape="$(merge_shape "$first_parent" "$merged_parent")"
  fi
  if [ "$shape" != lane ]; then
    own_paths="$(merge_own_paths "$rev_sha")"
    if [ -n "$own_paths" ]; then
      own_fail="$(own_content_message "${rev_sha:0:12}" "$own_paths")"
    elif [ "$shape" = pull ] && ! is_clean_merge "$rev_sha" "$first_parent" "$merged_parent"; then
      own_fail="$(clean_merge_message "${rev_sha:0:12}")"
    elif [ "$shape" = line ] && [ -n "$RANGE_BASE" ] && ! keeps_both_sides "$rev_sha" "$first_parent" "$merged_parent"; then
      # Before any receipt lookup, so no way of covering the merged parent can land a merge that drops a side.
      own_fail="$(clean_merge_message "${rev_sha:0:12}" line)"
      line_fail=1
    else
      for file in "${receipts[@]}"; do
        [ "$(field verdict "$file")" = "APPROVE" ] || continue
        r_base="$(field baseSha "$file")"
        r_head="$(field headSha "$file")"
        [ -n "$r_base" ] && [ -n "$r_head" ] || continue
        is_ancestor "$r_base" "$merged_parent" || continue
        is_ancestor "$merged_parent" "$r_head" || continue
        # The merge lands what the merged parent has and the first parent lacks, and a receipt base the first parent
        # already contains leaves none of that out. --base from verify-merge is merge-base(first, merged), so this is
        # the same test there; a range start (check-review-receipts A..B) can sit before a lane that branched later.
        if [ -n "$base_sha" ] && ! is_ancestor "$r_base" "$first_parent"; then continue; fi
        if is_self_receipt "$file"; then
          [ -z "$(independent_rejection "$r_head")" ] || continue
          # Judge exactly what the merge lands: its first parent against the merge commit. A range start before the
          # lane base would also count dev/build's own commits, and merge-base..merged misses a merge that takes the
          # lane's copy of a file dev/build changed, or a criss-cross where git picks the base that hides a revert.
          self_eligible "$first_parent" "$rev_sha" || { self_fail="${self_fail:-$SELF_REASON}"; continue; }
        fi
        printf '%s: APPROVE receipt %s..%s covers merged parent %s of %s\n' \
          "$PROG" "$r_base" "$r_head" "${merged_parent:0:12}" "${rev_sha:0:12}"
        return 0
      done
      # A stacked landing is covered by a contiguous chain of receipts that no lone receipt covers.
      chain_tried=1
      if [ -n "$base_sha" ] && chain_cover "$merged_parent" "$first_parent" "$rev_sha" "merged parent ${merged_parent:0:12} of ${rev_sha:0:12}"; then return 0; fi
      own_fail="${CHAIN_LANDING_FAIL:-$own_fail}"
    fi
  fi

  for file in "${receipts[@]}"; do
    r_base="$(field baseSha "$file")"
    r_head="$(field headSha "$file")"
    r_verdict="$(field verdict "$file")"
    [ -n "$r_base" ] && [ -n "$r_head" ] || fail "malformed receipt: $file"
    # A receipt only explains a failure when it is about this rev: it covers rev (so its base is what is wrong) or it
    # starts and ends on rev's line before rev (so it stops short). Any other receipt is some other lane's.
    if ! is_ancestor "$rev_sha" "$r_head"; then
      if is_ancestor "$r_base" "$rev_sha" && is_ancestor "$r_head" "$rev_sha"; then cover_fail="${cover_fail:-$file}"; fi
      continue
    fi
    if ! is_ancestor "$r_base" "$rev_sha"; then
      base_fail="${base_fail:-$file}"
      continue
    fi
    if [ -n "$base_sha" ] && ! is_ancestor "$r_base" "$base_sha"; then
      base_fail="${base_fail:-$file}"
      continue
    fi
    if [ "$r_verdict" != "APPROVE" ]; then
      verdict_fail="${verdict_fail:-$file}"
      continue
    fi
    if is_self_receipt "$file"; then
      # A self receipt may not cover a line merge that keeps_both_sides refused: its own range can read as docs-only
      # while the merge drops the merged parent's change, so only an independent receipt of the merge covers it.
      [ "$line_fail" = 0 ] || continue
      rejected="$(independent_rejection "$r_head")"
      if [ -n "$rejected" ]; then
        verdict_fail="${verdict_fail:-$rejected}"
        continue
      fi
      if ! self_eligible "${base_sha:-$r_base}" "$rev_sha"; then
        self_fail="${self_fail:-$SELF_REASON}"
        continue
      fi
    fi
    printf '%s: APPROVE receipt %s covers %s..%s\n' "$PROG" "$r_base" "$r_head" "$rev_sha"
    return 0
  done
  if [ -n "$base_sha" ] && [ -z "$chain_tried$own_fail" ] && chain_cover "$rev_sha" "$base_sha" "$rev_sha" "$rev_sha"; then return 0; fi
  own_fail="${CHAIN_LANDING_FAIL:-$own_fail}"

  if [ -n "$verdict_fail" ]; then
    fail "verdict is $(field verdict "$verdict_fail") for $rev_sha, not APPROVE ($verdict_fail)"
  fi
  if [ -n "$self_fail" ]; then
    fail "$self_fail"
  fi
  if [ -n "$own_fail" ]; then
    fail "$own_fail"
  fi
  if [ -n "$base_fail" ]; then
    fail "wrong base for $rev_sha: receipt base $(field baseSha "$base_fail") is not on the reviewed line${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
  fi
  if [ -n "$cover_fail" ]; then
    fail "range does not cover $rev_sha: receipt $(field baseSha "$cover_fail")..$(field headSha "$cover_fail") stops before it${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
  fi
  fail "no receipt for $rev_sha ($RECEIPTS_DIR has none that apply)${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
}

merged_heads_into() {
  local var_name="$1"
  local -a heads=()
  local merge_head sha
  if merge_head="$(git rev-parse --verify --quiet MERGE_HEAD)"; then
    heads+=("$merge_head")
  else
    # git deletes MERGE_HEAD before pre-merge-commit and exports GITHEAD_<sha>=<ref> instead.
    while IFS= read -r sha; do heads+=("$sha"); done \
      < <(env | sed -n 's/^GITHEAD_\([0-9a-f]\{40,64\}\)=.*/\1/p')
  fi
  eval "$var_name=(\${heads[@]+\"\${heads[@]}\"})"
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

cmd_verify_report_one() {
  local rev="${1:-HEAD}" landing_from="${2:-}" landing_to="${3:-}" rev_sha file report_path
  rev_sha="$(resolve_commit "$rev")"
  local covering="" self_fail=""
  for file in "$RECEIPTS_DIR"/*.json; do
    [ -f "$file" ] || continue
    ! is_self_receipt "$file" || continue
    if [ "$(field headSha "$file")" = "$rev_sha" ] && [ "$(field verdict "$file")" = "APPROVE" ]; then covering="$file"; break; fi
  done
  if [ -z "$covering" ]; then
    for file in "$RECEIPTS_DIR"/*.json; do
      [ -f "$file" ] || continue
      is_self_receipt "$file" || continue
      { [ "$(field headSha "$file")" = "$rev_sha" ] && [ "$(field verdict "$file")" = "APPROVE" ]; } || continue
      [ -z "$(independent_rejection "$rev_sha")" ] || continue
      if self_eligible "${landing_from:-$(field baseSha "$file")}" "${landing_to:-$rev_sha}"; then covering="$file"; break; fi
      self_fail="${self_fail:-$SELF_REASON}"
    done
  fi
  if chain_reports_for "$rev_sha" "$landing_from" "$landing_to" "$covering"; then return; fi
  [ -n "$covering" ] || [ -z "$self_fail" ] || fail "$self_fail"
  if [ -z "$covering" ]; then
    # A lane merging dev/build often merges a merge commit made there. verify accepts such a merge through the
    # receipt of its merged parent when the merge adds nothing of its own, so the report checked is that receipt's.
    local parent_list first_parent merged_parent
    parent_list="$(git rev-list --parents -n 1 "$rev_sha" | cut -d' ' -f2-)"
    if [ "$(printf '%s' "$parent_list" | wc -w | tr -d ' ')" = "2" ]; then
      first_parent="${parent_list%% *}"
      merged_parent="${parent_list#* }"
      if on_integration_line "$first_parent" && [ -z "$(merge_own_paths "$rev_sha")" ]; then
        printf '%s: %s is a merge on dev/build; checking the report of its merged parent %s\n' \
          "$PROG" "${rev_sha:0:12}" "${merged_parent:0:12}"
        cmd_verify_report_one "$merged_parent" "$first_parent" "$rev_sha"
        return
      fi
    fi
  fi
  [ -n "$covering" ] || fail "no APPROVE receipt names $rev_sha, so its report cannot be checked"
  report_path="$(field reportPath "$covering")"
  [ -f "$report_path" ] || fail "the receipt names $report_path but that file does not exist; the review evidence is gone"
  if [ "$(wc -l <"$report_path")" -lt 5 ]; then
    fail "$report_path is under five lines; a review that short cannot name what it read"
  fi
  grep -qaE 'APPROVE|approve|APPROVED' < "$report_path" \
    || fail "$report_path carries no approval line; the receipt says APPROVE but the report does not"
  local lane_path legacy=0
  lane_path="$(field laneReportPath "$covering")"
  ! landed_before_hardening "$rev_sha" || legacy=1
  if [ "$legacy" -eq 0 ]; then
    if is_self_receipt "$covering"; then
      report_rule "$report_path" "$rev_sha" APPROVE || fail "$RULE_REASON"
    else
      identity_rule "$(field reviewer "$covering")" "$(field author "$covering")" || fail "$RULE_REASON (receipt $covering; record it again)"
      report_rule "$report_path" "$rev_sha" APPROVE "$(field reviewer "$covering")" || fail "$RULE_REASON"
    fi
  fi
  if is_self_receipt "$covering"; then
    [ -z "$lane_path" ] || [ -f "$lane_path" ] || fail "the receipt names lane report $lane_path but that file does not exist; the lane evidence is gone"
  elif [ -z "$lane_path" ] && [ "$legacy" -eq 1 ]; then
    legacy_lane_report_rule "$covering" "" || fail "$RULE_REASON"
    printf '%s: warning: %s has no laneReportPath; the lane evidence is unverified (legacy receipt)\n' \
      "$PROG" "$covering" >&2
  elif [ -z "$lane_path" ]; then
    fail "LANE-REPORT: $covering names no lane report, so nothing shows the tests ran. Fix: record the receipt again with --evidence <lane report>."
  else
    [ -f "$lane_path" ] || fail "the receipt names lane report $lane_path but that file does not exist; the lane evidence is gone"
    if [ -n "$(field laneStatus "$covering")" ]; then
      lane_status_line_rule "$lane_path" "$(field headSha "$covering")" || fail "$RULE_REASON"
      printf '%s: lane report %s carries DONE-VERIFIED: executed=%s\n' "$PROG" "$lane_path" "$LANE_EXECUTED"
    else
      legacy_lane_report_rule "$covering" "$lane_path" || fail "$RULE_REASON"
      printf '%s: lane report %s carries DONE-VERIFIED: %s\n' "$PROG" "$lane_path" "$LANE_COUNT"
    fi
  fi
  printf '%s: review report %s covers %s\n' "$PROG" "$report_path" "$rev_sha"
}

cmd_verify_merge() {
  local -a merged_heads=()
  merged_heads_into merged_heads
  [ "${#merged_heads[@]}" -gt 0 ] || fail "no merge in progress: MERGE_HEAD and GITHEAD_* are missing"

  local head_sha merge_base merged tmp=""
  head_sha="$(resolve_commit HEAD)"
  if on_integration_line "$head_sha"; then
    local tree own_paths
    local -a commit_parents=(-p "$head_sha")
    for merged in "${merged_heads[@]}"; do commit_parents+=(-p "$merged"); done
    tree="$(git write-tree)" || fail "cannot write the index tree to check what this merge adds"
    tmp="$(GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-review-receipt}" GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-review-receipt@localhost}" \
      GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-review-receipt}" GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-review-receipt@localhost}" \
      git commit-tree "$tree" "${commit_parents[@]}" -m tmp)" || fail "cannot build the merge commit to check what it adds"
    own_paths="$(merge_own_paths "$tmp")"
    [ -z "$own_paths" ] || fail "$(own_content_message "the merge in progress" "$own_paths")"
  fi
  for merged in "${merged_heads[@]}"; do
    merge_base="$(git merge-base "$head_sha" "$merged")" || fail "HEAD and $merged share no history"
    cmd_verify --base "$merge_base" "$merged"
  done
  # merge-base..merged is not what this commit lands: the index can take the lane's copy of a file dev/build changed,
  # and in a criss-cross git may pick the base that hides a revert. Check the commit about to be made the way range
  # mode checks the merge commit once made, so a self receipt is judged on HEAD..merge and both modes agree.
  [ -z "$tmp" ] || cmd_verify --base "$head_sha" "$tmp" >/dev/null
}

cmd_range() {
  local base="${1:-dev/build}" merge_base
  resolve_commit "$base" >/dev/null
  merge_base="$(git merge-base "$base" HEAD)" || fail "HEAD and $base share no history"
  printf '%s..%s\n' "$merge_base" "$(resolve_commit HEAD)"
}

# A replace ref would make every read of a command judge another commit than the one that lands.
export GIT_NO_REPLACE_OBJECTS=1
command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
  record) cmd_record "$@" ;;
  range) cmd_range "$@" ;;
  verify) cmd_verify "$@" ;;
  verify-merge) cmd_verify_merge ;;
  verify-report) cmd_verify_report "$@" ;;
  direct-exempt) cmd_direct_exempt "$@" ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $command (record|range|verify|verify-merge|verify-report|direct-exempt)" ;;
esac
