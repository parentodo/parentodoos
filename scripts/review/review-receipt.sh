#!/bin/bash -p
# Review receipts: a merge is impossible without an APPROVE receipt.
#
#   record --range <base>..<head> --reviewer <id> --author <id> --verdict <APPROVE|REQUEST_CHANGES> \
#          --report <path> --evidence <lane report> [--allow-non-head] [--merge-only] [--migrate [--migrate-store <dir>]]
#   record --self --range <base>..<head> --reviewer <lane> --verdict APPROVE --report <lane report> [--allow-non-head]
#   range [<base branch>]           # prints <merge-base>..<HEAD> as fixed SHAs for --range; default base: dev/build
#   verify [--base <sha> [--range-base <sha>]] [--report] [<rev>]  # default rev: HEAD; --range-base: the start of the range rev landed in; --report also runs verify-report
#   verify-merge                    # verifies merge-base(HEAD, MERGE_HEAD)..MERGE_HEAD and, on dev/build, HEAD..merge
#   verify-report <rev>             # review report, and lane report when recorded
#   direct-exempt <rev>|--staged    # a direct docs/tests commit (or the staged change) that needs no receipt
#   export <base>..<head> --out <file>   # the receipts of heads in the range, with their report copies, as a tar
#   import <file> [--replace]       # checks an export like record would, then adds it to this clone's store
#   legacy-before                   # the dev/build commit a receipt without report copies must be in the history of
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
# is docs or tests by the tier tool of the range's base, and no test was removed or renamed (self_eligible); otherwise an
# independent receipt is required. An independent receipt is always preferred.
set -euo pipefail

PROG=review-receipt

fail() { printf '%s: %s\n' "$PROG" "$1" >&2; exit 1; }

# GIT_NO_REPLACE_OBJECTS turns off replace refs only: git still reads info/grafts, so a grafts file stops the run.
export GIT_NO_REPLACE_OBJECTS=1
# The pathspec env vars change what a pathspec such as ":(top)<path>" matches, and so where the legacy cutoff walk lands.
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS
# One git process reads every metadata value; the order it prints is pinned in review-receipt-git-budget.test.js.
# A parent that already read them passes them in PARENTODO_GIT_META (internal: only these scripts set it).
GIT_META="${PARENTODO_GIT_META:-$(git rev-parse --path-format=absolute --git-dir --git-common-dir --git-path info/grafts --is-shallow-repository)}"
IFS=$'\n' read -r -d '' GIT_DIR_ABS COMMON_DIR GRAFTS SHALLOW_FLAG <<<"$GIT_META" || true
[ ! -e "$GRAFTS" ] || fail "GRAFTS: $GRAFTS rewrites commit parents, so no ancestry test of a receipt can be trusted, at $GRAFTS:1. Fix: turn the grafts into replace refs with git replace --convert-graft-file (receipt checks ignore those), or delete the file."
if [ "$SHALLOW_FLAG" = true ]; then
  SHALLOW="${GIT_SHALLOW_FILE:-$(git rev-parse --path-format=absolute --git-path shallow)}"
  fail "SHALLOW: $SHALLOW cuts the history, so a commit it names has no parents and no ancestry test of a receipt can be trusted, at $SHALLOW:1. Fix: git fetch --unshallow, or unset GIT_SHALLOW_FILE when it names that file."
fi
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
# shellcheck source=scripts/review/lib/legacy-cutoff.sh
source "$SCRIPT_DIR/lib/legacy-cutoff.sh"
# shellcheck source=scripts/review/lib/report-store.sh
source "$SCRIPT_DIR/lib/report-store.sh"
# shellcheck source=scripts/review/lib/merge-scope.sh
source "$SCRIPT_DIR/lib/merge-scope.sh"
# shellcheck source=scripts/review/lib/migrate-rule.sh
source "$SCRIPT_DIR/lib/migrate-rule.sh"
# shellcheck source=scripts/review/lib/verify-report.sh
source "$SCRIPT_DIR/lib/verify-report.sh"

# git merge-base --is-ancestor exits 1 for "no"; any other non-zero exit is an error (git-merge-base(1)).
is_ancestor() {
  local rc=0 err
  err="$(git merge-base --is-ancestor "$1" "$2" 2>&1)" || rc=$?
  [ "$rc" -gt 1 ] || return "$rc"
  git cat-file -e "$1^{commit}" 2>/dev/null && git cat-file -e "$2^{commit}" 2>/dev/null || return 1
  printf '%s\n' "$err" >&2
  fail "ANCESTRY: git cannot tell whether ${1:0:12} is an ancestor of ${2:0:12} (git exit $rc, its error is above), so no receipt check that rests on it can be trusted, at $1. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and check again."
}

# shellcheck source=scripts/review/lib/receipt-field.sh
source "$SCRIPT_DIR/lib/receipt-field.sh"

# git resolves any revision expression (gitrevisions), so a receipt sha must match FULL_SHA before git reads it.
FULL_SHA='^[0-9a-f]{40}$'

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# A merge of more than two parents lands several lanes at once; a receipt covers one merged lane per merge, so it is
# refused rather than left to guess which lane the receipt is for.
octopus_fail() {
  fail "OCTOPUS: $1 has more than two parents, and a receipt covers one merged lane per merge. Fix: undo that merge and merge each lane on its own (git merge --no-ff <lane>), each with its own receipt."
}

octopus_rule() {
  local octopus
  octopus="$(git rev-list --min-parents=3 -n 1 "$@")" \
    || fail "WALK: git cannot walk $* (its error is above), so a merge of more than two parents in it cannot be ruled out. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and check again."
  [ -z "$octopus" ] || octopus_fail "commit $octopus"
}
# An independent receipt at this head that is not APPROVE: a lane may not self-approve past it.
independent_rejection() {
  local file="$RECEIPTS_DIR/$1.json"
  if [ -f "$file" ] && [ "$(field verdict "$file")" != "APPROVE" ]; then printf '%s' "$file"; fi
  return 0
}

is_self_receipt() { [ "$(field kind "$1")" = "self" ]; }

usage() {
  LC_ALL=C awk 'NR > 1 && !/^#/ { exit } NR > 1' < "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

cmd_record() {
  local range="" reviewer="" author="" verdict="" report="" evidence="" allow_non_head=0 self=0 merge_only=0 migrate=0 migrate_store=""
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
      --merge-only) merge_only=1; shift ;;
      --migrate) migrate=1; shift ;;
      --migrate-store) [ $# -ge 2 ] || fail "--migrate-store needs a value"; migrate_store="$2"; shift 2 ;;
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
  # --migrate only completes a receipt that already exists: it adds the report copies a new rule wants to a review that
  # was recorded before the rule, from a tool that may predate it. Every judged field must match that receipt, so it can
  # never turn a stale tool into a new judgment. Normal records still need the current tool.
  [ "$migrate" -eq 1 ] || tool_current_rule || fail "$RULE_REASON"

  local base head base_sha head_sha worktree_head
  base="${range%%..*}"
  head="${range#*..}"
  [ -n "$base" ] && [ -n "$head" ] || fail "range must be <base>..<head>"
  base_sha="$(resolve_commit "$base")"
  head_sha="$(resolve_commit "$head")"
  worktree_head="$(resolve_commit HEAD)"
  if [ "$allow_non_head" -eq 0 ] && [ "$head_sha" != "$worktree_head" ]; then
    fail "range head $head_sha is not this worktree's HEAD; pass --allow-non-head to record it anyway"
  fi
  [ -n "$base_sha" ] || fail "could not resolve base $base"
  [ "$migrate" -eq 0 ] || migrate_rule "$self" "$head_sha" "$base_sha" "$reviewer" "$author" "$verdict" "${migrate_store:-$RECEIPTS_DIR}" "$merge_only" "$report" "$evidence"
  record_link_rules "$base_sha" "$head_sha" "$self" "$verdict" || fail "$CHAIN_REASON"
  if ! is_ancestor "$base_sha" "$head_sha"; then
    fail "base $base_sha is not an ancestor of head $head_sha: record the range your reviewer actually read, i.e. --range \$(git merge-base <base> HEAD)..HEAD, or merge the base into this worktree first"
  fi

  if [ "$merge_only" -eq 1 ]; then
    [ "$self" -eq 0 ] || fail "MERGE-ONLY: a self receipt cannot be merge-only. Fix: record the short merge review as an independent receipt (--reviewer, --author, --evidence), or record the lane's own review with --self and no --merge-only."
    merge_only_shape "$head_sha" "$base_sha" "--merge-only records a review of one merge of dev/build into a lane" || fail "$SCOPE_REASON"
  fi

  local kind=independent suffix="" lane_status=""
  if [ "$self" -eq 1 ]; then
    kind=self
    suffix=".self"
    if [ "$verdict" = "APPROVE" ]; then self_eligible "$base_sha" "$head_sha" || fail "$SELF_REASON"; fi
    report_rule "$report" "$head_sha" "$verdict" || fail "$RULE_REASON"
  else
    identity_rule "$reviewer" "$author" || fail "$RULE_REASON"
    reviewer_session_rule "$reviewer" || fail "$RULE_REASON"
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

  if [ "$head_sha" = "$worktree_head" ]; then
    local dirty="$({ node "$SCRIPT_DIR/../verify/lib/tree-bytes.js" 2>&1 || [ $? -le 2 ] || echo "? scripts/verify/lib/tree-bytes.js failed"; } | sed -n '1,5p')"
    [ -z "$dirty" ] || fail "TREE-DIRTY: this worktree has uncommitted or untracked files, so what was tested is not the commit under review:"$'\n'"$dirty"$'\n'"Fix: commit the finished work (the review then has to cover the new head) or remove the files, and record again."
  fi

  mkdir -p "$RECEIPTS_DIR"
  local out="$RECEIPTS_DIR/$head_sha$suffix.json" tmp report_sha lane_sha=""
  store_report "$report"
  report_sha="$STORED_SHA"
  if [ -n "$evidence" ]; then store_report "$evidence"; lane_sha="$STORED_SHA"; fi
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
    [ "$merge_only" -eq 0 ] || printf '  "scope": "merge",\n'
    printf '  "verdict": "%s",\n' "$verdict"
    printf '  "reportPath": "%s",\n' "$(json_escape "$report")"
    printf '  "reportSha256": "%s",\n' "$report_sha"
    [ -z "$evidence" ] || printf '  "laneReportPath": "%s",\n' "$(json_escape "$evidence")"
    [ -z "$lane_sha" ] || printf '  "laneReportSha256": "%s",\n' "$lane_sha"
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
  local base_hint="" rev="HEAD" with_report=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) [ $# -ge 2 ] || fail "--base needs a value"; base_hint="$2"; shift 2 ;;
      --range-base) [ $# -ge 2 ] || fail "--range-base needs a value"; RANGE_BASE="$(resolve_commit "$2")"; shift 2 ;;
      --report) with_report=1; shift ;;
      -*) fail "unknown argument: $1" ;;
      *) rev="$1"; shift ;;
    esac
  done
  [ -z "$RANGE_BASE" ] || [ -n "$base_hint" ] || fail "--range-base needs --base: alone it would widen plain verify"

  local rev_sha base_sha=""
  rev_sha="$(resolve_commit "$rev")"
  if [ -n "$base_hint" ]; then
    base_sha="$(resolve_commit "$base_hint")"
    octopus_rule "$rev_sha" "^$base_sha"
  else
    octopus_rule --no-walk "$rev_sha"
  fi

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
  local out
  if ! { [ "${#candidates[@]}" -gt 0 ] && [ "${#candidates[@]}" -lt "${#found[@]}" ] \
    && out="$(verify_with "$rev_sha" "$base_sha" "${candidates[@]}" 2>/dev/null)"; }; then
    out="$(verify_with "$rev_sha" "$base_sha" "${found[@]}")" || exit 1
  fi
  local cover="${out##*$'\n'}"
  printf '%s\n' "${out%$'\n'*}"
  [ "$with_report" -eq 1 ] || return 0
  local name report_judges_rev="" cover_is_named=""
  landed_lane_head "$rev_sha"
  [ -z "$LANDED_LANE" ] || report_judges_rev=1
  for name in "$rev_sha" $LANDED_LANE; do
    ! names_a_receipt "$name" || report_judges_rev=1
    ! receipt_named "$cover" "$name" || cover_is_named=1
  done
  if [ -z "$report_judges_rev" ] || [ -n "$cover_is_named" ]; then
    local scanned=""
    for file in "${found[@]}"; do [ "$file" != "$cover" ] || scanned=1; done
    [ -n "$scanned" ] || fail "verify chose $cover, which is no receipt file that verify read from $RECEIPTS_DIR"
    receipt_reports "$cover" "$(field headSha "$cover")"
  fi
  [ -z "$report_judges_rev" ] || cmd_verify_report_one "$rev_sha"
}

verify_with() {
  local rev_sha="$1" base_sha="$2" file
  shift 2
  local -a found=("$@") receipts=()
  # Independent receipts first, so a self receipt is only consulted when none of them applies.
  for file in "${found[@]}"; do if ! is_self_receipt "$file"; then receipts+=("$file"); fi; done
  for file in "${found[@]}"; do if is_self_receipt "$file"; then receipts+=("$file"); fi; done

  local r_base r_head r_verdict base_fail="" cover_fail="" verdict_fail="" self_fail="" scope_fail="" own_fail="" rejected="" line_fail=0 lane_fail="" CHAIN_REASON="" CHAIN_LANDING_FAIL="" chain_tried=""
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
    elif is_ancestor "$merged_parent" "$first_parent"; then
      # git merge makes no commit for a head it already has; git commit-tree does, and lands no change of that head.
      own_fail="the merged parent ${merged_parent:0:12} of ${rev_sha:0:12} is already in its first parent ${first_parent:0:12}, so the merge lands nothing of that lane and the lane's receipt cannot cover it. Fix: undo the merge and land the change through a lane with its own receipt."
    elif [ "$shape" = pull ] && ! is_clean_merge "$rev_sha" "$first_parent" "$merged_parent"; then
      own_fail="$(clean_merge_message "${rev_sha:0:12}")"
    elif [ "$shape" = line ] && { [ -n "$RANGE_BASE" ] || [ -n "${MERGE_TREE_CHECK:-}" ]; } && ! keeps_both_sides "$rev_sha" "$first_parent" "$merged_parent"; then
      # Before any receipt lookup, so no way of covering the merged parent can land a merge that drops a side. This
      # runs for the merge being committed (MERGE_TREE_CHECK) as well as for a range, so a receipt of the merged
      # parent or a chain over it cannot land a pick that drops the first parent's change.
      own_fail="$(clean_merge_message "${rev_sha:0:12}" line)"
      line_fail=1
    else
      for file in "${receipts[@]}"; do
        [ "$(field verdict "$file")" = "APPROVE" ] || continue
        r_base="$(field baseSha "$file")"
        r_head="$(field headSha "$file")"
        [[ "$r_base" =~ $FULL_SHA ]] && [[ "$r_head" =~ $FULL_SHA ]] || continue
        receipt_named "$file" "$r_head" || continue
        is_ancestor "$r_base" "$merged_parent" || continue
        is_ancestor "$merged_parent" "$r_head" || continue
        # The merge lands what the merged parent has and the first parent lacks, and a receipt base the first parent
        # already contains leaves none of that out. --base from verify-merge is merge-base(first, merged), so this is
        # the same test there; a range start (check-review-receipts A..B) can sit before a lane that branched later.
        if [ -n "$base_sha" ] && ! is_ancestor "$r_base" "$first_parent"; then continue; fi
        merge_scope_rule "$file" "$merged_parent" || { scope_fail="${scope_fail:-$SCOPE_REASON}"; continue; }
        if is_self_receipt "$file"; then
          [ -z "$(independent_rejection "$r_head")" ] || continue
          # Judge exactly what the merge lands: its first parent against the merge commit. A range start before the
          # lane base would also count dev/build's own commits, and merge-base..merged misses a merge that takes the
          # lane's copy of a file dev/build changed, or a criss-cross where git picks the base that hides a revert.
          self_eligible "$first_parent" "$rev_sha" || { self_fail="${self_fail:-$SELF_REASON}"; continue; }
        fi
        printf '%s: APPROVE receipt %s..%s covers merged parent %s of %s\n%s\n' \
          "$PROG" "$r_base" "$r_head" "${merged_parent:0:12}" "${rev_sha:0:12}" "$file"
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
    [[ "$r_base" =~ $FULL_SHA ]] && [[ "$r_head" =~ $FULL_SHA ]] || fail "malformed receipt: $file (baseSha and headSha must be full commit SHAs, as record writes them)"
    receipt_named "$file" "$r_head" || continue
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
    local judge_base="${base_sha:-$r_base}"
    if [ -n "$base_sha" ] && ! is_ancestor "$r_base" "$base_sha"; then
      if [ "$base_sha" = "$first_parent" ] && [ "$r_base" = "$merged_parent" ] \
        && on_integration_line "$merged_parent" && ! on_integration_line "$first_parent"; then
        judge_base="$merged_parent"
      else
        base_fail="${base_fail:-$file}"
        continue
      fi
    fi
    # A lane that folded the base into itself is covered only by a receipt that starts at the merged-in base commit, so
    # dev/build fast-forwarded onto such a lane cannot be covered by an ancestor-based receipt. The range base here is
    # the folded-in base (it is on the line), while the merge's first parent is the lane's side. A merge-only receipt is
    # exempt here: merge_scope_rule judges it against the lane's own receipt.
    if [ -n "${merged_parent:-}" ] && [ "$shape" = lane ] && on_integration_line "${merged_parent}" \
      && [ "$(field scope "$file")" != merge ] && [ "$r_base" != "$merged_parent" ]; then
      lane_fail="${lane_fail:-the lane merged ${merged_parent:0:12} into itself, so this merge is covered only by a receipt whose base is ${merged_parent:0:12}; receipt ${file##*/} starts at ${r_base:0:12}, so it does not review the merged-in base (@ $file)}"
      continue
    fi
    if [ "$r_verdict" != "APPROVE" ]; then
      verdict_fail="${verdict_fail:-$file}"
      continue
    fi
    merge_scope_rule "$file" "$rev_sha" || { scope_fail="${scope_fail:-$SCOPE_REASON}"; continue; }
    if is_self_receipt "$file"; then
      # A self receipt may not cover a line merge that keeps_both_sides refused: its own range can read as docs-only
      # while the merge drops the merged parent's change, so only an independent receipt of the merge covers it.
      [ "$line_fail" = 0 ] || continue
      rejected="$(independent_rejection "$r_head")"
      if [ -n "$rejected" ]; then
        verdict_fail="${verdict_fail:-$rejected}"
        continue
      fi
      if ! self_eligible "$judge_base" "$rev_sha"; then
        self_fail="${self_fail:-$SELF_REASON}"
        continue
      fi
    fi
    printf '%s: APPROVE receipt %s covers %s..%s\n%s\n' "$PROG" "$r_base" "$r_head" "$rev_sha" "$file"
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
  if [ -n "$scope_fail" ]; then
    fail "$scope_fail"
  fi
  if [ -n "$own_fail" ]; then
    fail "$own_fail"
  fi
  if [ -n "$lane_fail" ]; then
    fail "$lane_fail${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
  fi
  if [ -n "$base_fail" ]; then
    fail "wrong base for $rev_sha: receipt base $(field baseSha "$base_fail") is not on the reviewed line${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
  fi
  if [ -n "$cover_fail" ]; then
    fail "range does not cover $rev_sha: receipt $(field baseSha "$cover_fail")..$(field headSha "$cover_fail") stops before it${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
  fi
  fail "no receipt for $rev_sha ($RECEIPTS_DIR has none that apply)${CHAIN_REASON:+ (chain: $CHAIN_REASON)}"
}

cmd_verify_merge() {
  local -a merged_heads=()
  merged_heads_into merged_heads
  [ "${#merged_heads[@]}" -gt 0 ] || fail "no merge in progress: MERGE_HEAD and GITHEAD_* are missing"
  [ "${#merged_heads[@]}" -eq 1 ] || octopus_fail "the merge in progress"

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
    own_paths="$(merge_own_paths "$tmp")" || exit 1
    [ -z "$own_paths" ] || fail "$(own_content_message "the merge in progress" "$own_paths")"
  fi
  for merged in "${merged_heads[@]}"; do
    merge_base="$(git merge-base "$head_sha" "$merged")" || fail "HEAD and $merged share no history"
    cmd_verify --base "$merge_base" "$merged"
  done
  # merge-base..merged is not what this commit lands: the index can take the lane's copy of a file dev/build changed,
  # and in a criss-cross git may pick the base that hides a revert. Check the commit about to be made the way range
  # mode checks the merge commit once made: a self receipt is judged on HEAD..merge, either mode refuses a merge that
  # drops a side, and both modes agree.
  [ -z "$tmp" ] || MERGE_TREE_CHECK=1 cmd_verify --base "$head_sha" "$tmp" >/dev/null
}

cmd_range() {
  local base="${1:-refs/heads/dev/build}" merge_base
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
  export) cmd_export "$@" ;;
  import) cmd_import "$@" ;;
  legacy-before) cmd_legacy_before ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $command (record|range|verify|verify-merge|verify-report|direct-exempt|export|import|legacy-before)" ;;
esac
