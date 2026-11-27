#!/usr/bin/env bash
# Review receipts: a merge is impossible without an APPROVE receipt.
#
#   record --range <base>..<head> --reviewer <id> --author <id> --verdict <APPROVE|REQUEST_CHANGES> \
#          --report <path> --evidence <lane report> [--allow-non-head] [--attacker-transcript <id>=<path>]...
#   record --self --range <base>..<head> --reviewer <lane> --verdict APPROVE --report <lane report> [--allow-non-head]
#   record --kind attack --range <fork from dev/build>..<head> --author <id> --attacker agent:claude:<agent id> \
#          --verdict <APPROVE|REQUEST_CHANGES> [--evidence <lane report>]   # --kind independent|attack|self; --self is --kind self
#   admit-attack [<from> <to>]      # whether an attack receipt may cover the range of "range" (judged by the tool at its base)
#   range [<base branch>]           # prints <merge-base>..<HEAD> as fixed SHAs for --range; default base: dev/build
#   verify [--base <sha>] [--report] [<rev>]   # default rev: HEAD; --report also runs verify-report on the receipt that covers it
#   verify-merge                    # verifies merge-base(HEAD, MERGE_HEAD)..MERGE_HEAD and, on dev/build, HEAD..merge
#   verify-report <rev>             # review report, and lane report when recorded
#   prereview-brief --head <sha>    # the standard brief a pre-review attacker gets as its first prompt (author may add scope after it)
#   direct-exempt <rev>|--staged    # a direct docs/tests commit (or the staged change) that needs no receipt
#   export <base>..<head> --out <file>   # the receipts of heads in the range, with their report copies, as a tar
#   import <file> [--replace]       # checks an export like record would, then adds it to this clone's store
#
# An id is agent:<runtime>:<session or agent id> or human:<name>. Reviewer and author differ, an agent session
# cannot record a human review, and the review report names the reviewer id and the head commit. The worktree is
# clean when a receipt is recorded. This makes a forged review visible in the receipt; it cannot make one impossible.
#
# record and import run only from local dev/build's scripts/review, or from a lane's committed copy
# that dev/build has not changed since the branch point (lib/report-store.sh).
# Receipts live in <git-common-dir>/parentodo-review-receipts/<head-sha>.json (kind
# "independent"; a receipt with no kind is a legacy independent one), so every worktree of a
# clone sees them. PARENTODO_REVIEW_RECEIPTS_DIR overrides that location for CI checkouts
# that carry receipts from another job.
# reports/<sha256>.md there holds the copy of each report a receipt names.
# --self records the lane's own review (--reviewer is the lane name, --report its report) as
# <head-sha>.self.json with kind "self". It only counts when every file in the landing range
# is docs or tests and no test was removed or renamed (self_eligible); otherwise an
# independent receipt is required. An independent receipt is always preferred.
# --kind attack records the review of the pre-review attacker as <head-sha>.attack with kind "attack": the tool lifts the
# attacker's closing message from its transcript. It only counts when the tool of the landing's base commit rates the
# landing T0, T1 or T2 and the landing touches no judge or policy file (lib/attack-receipt.sh, lib/receipt-kinds.sh).
set -euo pipefail

PROG=review-receipt

fail() { printf '%s: %s\n' "$PROG" "$1" >&2; exit 1; }

# Receipt checks test commit ancestry against pins (LEGACY_BEFORE, REPORT_SINCE, HARDENED_SINCE) and receipt ranges.
# A local replace ref or grafts file can make any commit look like an ancestor of a pin, so git here reads the
# history as committed: replace refs off, and no run at all with a grafts file, which git reads even with them off.
# A shallow file (or GIT_SHALLOW_FILE) cuts parents off, so "not an ancestor" can hide a landing: no run with one either.
# The commit-graph stays on: a graph that lies about parents is a hand-patched binary, a forgery like a forged receipt.
export GIT_NO_REPLACE_OBJECTS=1
GRAFTS="$(git rev-parse --path-format=absolute --git-path info/grafts)"
[ ! -e "$GRAFTS" ] || fail "GRAFTS: $GRAFTS rewrites commit parents, so no ancestry test of a receipt can be trusted, at $GRAFTS:1. Fix: turn the grafts into replace refs with git replace --convert-graft-file (receipt checks ignore those), or delete the file."
if [ "$(git rev-parse --is-shallow-repository)" = true ]; then
  SHALLOW="${GIT_SHALLOW_FILE:-$(git rev-parse --path-format=absolute --git-path shallow)}"
  fail "SHALLOW: $SHALLOW cuts the history, so a commit it names has no parents and no ancestry test of a receipt can be trusted, at $SHALLOW:1. Fix: git fetch --unshallow, or unset GIT_SHALLOW_FILE when it names that file."
fi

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
# shellcheck source=scripts/review/lib/risk-tier.sh
source "$SCRIPT_DIR/lib/risk-tier.sh"
# shellcheck source=scripts/review/lib/receipt-kinds.sh
source "$SCRIPT_DIR/lib/receipt-kinds.sh"
# shellcheck source=scripts/review/lib/covering-candidates.sh
source "$SCRIPT_DIR/lib/covering-candidates.sh"
# shellcheck source=scripts/review/lib/report-rules.sh
source "$SCRIPT_DIR/lib/report-rules.sh"
# shellcheck source=scripts/review/lib/direct-exempt.sh
source "$SCRIPT_DIR/lib/direct-exempt.sh"
# shellcheck source=scripts/review/lib/report-store.sh
source "$SCRIPT_DIR/lib/report-store.sh"
# shellcheck source=scripts/review/lib/verify-report.sh
source "$SCRIPT_DIR/lib/verify-report.sh"
# shellcheck source=scripts/review/lib/prereview-rules.sh
source "$SCRIPT_DIR/lib/prereview-rules.sh"
# shellcheck source=scripts/review/lib/attack-receipt.sh
source "$SCRIPT_DIR/lib/attack-receipt.sh"

# git merge-base --is-ancestor says no with exit 1. Any other exit is git failing (a commit object missing between the
# two), and reading that as no skips the refusals it guards, such as a merged parent already in the first parent. A
# receipt can name a commit this clone lacks (a lane head never fetched here); that one is no ancestor of anything here.
is_ancestor() {
  local rc=0 err
  err="$(git merge-base --is-ancestor "$1" "$2" 2>&1)" || rc=$?
  [ "$rc" -gt 1 ] || return "$rc"
  git cat-file -e "$1^{commit}" 2>/dev/null && git cat-file -e "$2^{commit}" 2>/dev/null || return 1
  printf '%s\n' "$err" >&2
  fail "ANCESTRY: git cannot tell whether ${1:0:12} is an ancestor of ${2:0:12} (git exit $rc, its error is above), so no receipt check that rests on it can be trusted, at $1. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and check again."
}

field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" < "$2" | sed -n 1p; }

# record writes baseSha and headSha as full SHAs. Any other text is a revision expression, which git resolves to a
# commit the receipt does not name.
FULL_SHA='^[0-9a-f]{40}$'

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# The merge direction that needs a receipt of its own: the first parent sits on dev/build (or there is no dev/build),
# i.e. the integration line takes a lane. A lane merging dev/build into itself is the other direction.
on_integration_line() {
  local integ
  integ="$(git rev-parse --verify --quiet refs/heads/dev/build 2>/dev/null || true)"
  [ -z "$integ" ] || is_ancestor "$1" "$integ"
}

# Paths where a merge commit holds content that neither parent had: an added or removed line in every parent's column
# (a conflict resolution that only keeps lines from the sides shows none), a binary, or a mode-only change.
# Through a variable, so a git that dies fails here instead of reading as no content of its own.
merge_own_paths() {
  local parents diff
  parents="$(git rev-list --parents -n 1 "$1" | wc -w | tr -d ' ')"
  diff="$(git -c core.quotePath=false diff-tree -p --cc --no-commit-id "$1")" \
    || fail "MERGE-DIFF: git cannot read the diff of merge ${1:0:12} against its parents (its error is above), so what the merge adds of its own is unknown, at $1. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and check again."
  printf '%s\n' "$diff" | LC_ALL=C n="$((parents - 1))" awk 'BEGIN { n = ENVIRON["n"] + 0 }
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

usage() {
  LC_ALL=C awk 'NR > 1 && !/^#/ { exit } NR > 1' < "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

# The worktree is clean when a receipt for its HEAD is recorded, so what was tested is the commit under review.
clean_tree_rule() {
  local dirty
  [ "$1" = "$(resolve_commit HEAD)" ] || return 0
  dirty="$(git status --porcelain | sed -n '1,5p')"
  [ -n "$dirty" ] || return 0
  RULE_REASON="TREE-DIRTY: this worktree has uncommitted or untracked files, so what was tested is not the commit under review:"$'\n'"$dirty"$'\n'"Fix: commit the finished work (the review then has to cover the new head) or remove the files, and record again."
  return 1
}

cmd_record() {
  local range="" reviewer="" author="" verdict="" report="" evidence="" allow_non_head=0 kind="" attacker="" overrides="" transcripts="" playbook=""
  local kind_is="--self is --kind self; give the kind once"
  while [ $# -gt 0 ]; do
    case "$1" in
      --range) [ $# -ge 2 ] || fail "--range needs a value"; range="$2"; shift 2 ;;
      --reviewer) [ $# -ge 2 ] || fail "--reviewer needs a value"; reviewer="$2"; shift 2 ;;
      --author) [ $# -ge 2 ] || fail "--author needs a value"; author="$2"; shift 2 ;;
      --verdict) [ $# -ge 2 ] || fail "--verdict needs a value"; verdict="$2"; shift 2 ;;
      --report) [ $# -ge 2 ] || fail "--report needs a value"; report="$2"; shift 2 ;;
      --evidence) [ $# -ge 2 ] || fail "--evidence needs a value"; evidence="$2"; shift 2 ;;
      --allow-non-head) allow_non_head=1; shift ;;
      --self) [ -z "$kind" ] || fail "$kind_is"; kind=self; shift ;;
      --kind) [ $# -ge 2 ] || fail "--kind needs a value"; [ -z "$kind" ] || fail "$kind_is"; kind="$2"; shift 2 ;;
      --attacker) [ $# -ge 2 ] || fail "--attacker needs a value"; attacker="$2"; shift 2 ;;
      --attacker-transcript) [ $# -ge 2 ] && [[ "$2" == *=* ]] || fail "--attacker-transcript needs <id>=<path>"; overrides+="$2"$'\n'; shift 2 ;;
      *) fail "unknown argument: $1" ;;
    esac
  done

  kind="${kind:-independent}"
  [ -n "$(receipt_suffix "$kind")" ] || fail "--kind must be independent, attack or self"
  [ -n "$range" ] || fail "record needs --range <base>..<head>"
  [ -n "$verdict" ] || fail "record needs --verdict <APPROVE|REQUEST_CHANGES>"
  if [ "$kind" = attack ]; then
    [ -z "$reviewer$report$overrides" ] || fail "ATTACK-ID: an attack receipt takes no --reviewer, --report or --attacker-transcript: the attacker is the reviewer, and the tool lifts its review from its transcript. Fix: pass --author, --attacker agent:claude:<agent id> and --evidence <lane report>."
  else
    [ -z "$attacker" ] || fail "--attacker is for --kind attack; other kinds name their attackers in the lane report"
    [ -n "$reviewer" ] || fail "record needs --reviewer <name>"
    [ -n "$report" ] || fail "record needs --report <path>"
  fi
  case "$range" in *...*) fail "range must be <base>..<head>, not a three-dot range" ;; esac
  case "$range" in *..*) ;; *) fail "range must be <base>..<head>" ;; esac
  case "$verdict" in APPROVE|REQUEST_CHANGES) ;; *) fail "verdict must be APPROVE or REQUEST_CHANGES" ;; esac
  [ "$kind" = attack ] || [ -f "$report" ] || fail "report path does not exist: $report"
  [ -z "$evidence" ] || [ -f "$evidence" ] || fail "evidence path does not exist: $evidence"
  tool_current_rule || fail "$RULE_REASON"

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
  if ! is_ancestor "$base_sha" "$head_sha"; then
    fail "base $base_sha is not an ancestor of head $head_sha: record the range your reviewer actually read, i.e. --range \$(git merge-base <base> HEAD)..HEAD, or merge the base into this worktree first"
  fi

  if [ "$kind" = attack ]; then
    record_attack "$base_sha" "$head_sha" "$author" "$attacker" "$verdict" "$evidence"
    return
  fi

  local self=0 lane_status=""
  [ "$kind" != self ] || self=1
  if [ "$self" -eq 1 ]; then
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

  if [ "$verdict" = "APPROVE" ] && prereview_applies "$head_sha"; then
    prereview_rule "$([ "$self" -eq 1 ] && printf '%s' "$report" || printf '%s' "$evidence")" "$head_sha" "$author" "$reviewer" || fail "$RULE_REASON"
    playbook_rule "$([ "$self" -eq 1 ] && printf '%s' "$report" || printf '%s' "$evidence")" "$author" 1 || fail "$RULE_REASON"
    prereview_find_transcripts "$head_sha" "$overrides" || fail "$RULE_REASON"
    transcripts="$PREREVIEW_ENTRIES"
    playbook="$PLAYBOOK_PATH $PLAYBOOK_SHA"
  fi

  clean_tree_rule "$head_sha" || fail "$RULE_REASON"

  mkdir -p "$RECEIPTS_DIR"
  local out="$RECEIPTS_DIR/$head_sha$(receipt_suffix "$kind")" tmp report_sha lane_sha=""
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
    printf '  "verdict": "%s",\n' "$verdict"
    printf '  "reportPath": "%s",\n' "$(json_escape "$report")"
    printf '  "reportSha256": "%s",\n' "$report_sha"
    [ -z "$evidence" ] || printf '  "laneReportPath": "%s",\n' "$(json_escape "$evidence")"
    [ -z "$lane_sha" ] || printf '  "laneReportSha256": "%s",\n' "$lane_sha"
    [ -z "$lane_status" ] || printf '  "laneStatus": "%s",\n' "$lane_status"
    [ -z "$playbook" ] || printf '  "playbook": "%s",\n' "$(json_escape "$playbook")"
    [ -z "$transcripts" ] || printf '  "attackerTranscripts": "%s",\n' "$(json_escape "$transcripts")"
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
      --report) with_report=1; shift ;;
      -*) fail "unknown argument: $1" ;;
      *) rev="$1"; shift ;;
    esac
  done

  local rev_sha base_sha=""
  rev_sha="$(resolve_commit "$rev")"
  if [ -n "$base_hint" ]; then base_sha="$(resolve_commit "$base_hint")"; fi

  local file
  receipt_files
  [ "${#RECEIPT_FILES[@]}" -gt 0 ] || fail "no receipt for $rev_sha ($RECEIPTS_DIR has none)"
  local -a found=("${RECEIPT_FILES[@]}")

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
  local scanned=""
  for file in "${found[@]}"; do [ "$file" != "$cover" ] || scanned=1; done
  [ -n "$scanned" ] || fail "verify chose $cover, which is no receipt file that verify read from $RECEIPTS_DIR"
  receipt_reports "$cover" "$(field headSha "$cover")" "$rev_sha"
}

# On success the last line of output is the covering receipt file, which cmd_verify strips.
verify_with() {
  local rev_sha="$1" base_sha="$2" file
  shift 2
  # The receipts come in the order of receipt_files: a weaker kind is only consulted when no stronger one applies.
  local -a receipts=("$@")

  local r_base r_head r_verdict base_fail="" cover_fail="" verdict_fail="" admit_fail="" own_fail=""
  # A merge on the integration branch combines one already receipted lane with the base and changes nothing of its
  # own, so that lane's receipt covers the merge. A lane merging the base INTO itself is the other direction: its own
  # side is unreviewed, so that merge is never covered this way - identified by its second parent being an ancestor of
  # dev/build. Without this rule every lane merge made the next lane's merge unmergeable.
  local parent_list first_parent merged_parent own_paths
  parent_list="$(git rev-list --parents -n 1 "$rev_sha" 2>/dev/null | cut -d' ' -f2-)"
  if [ "$(printf '%s' "$parent_list" | wc -w | tr -d ' ')" = "2" ]; then
    first_parent="$(printf '%s' "$parent_list" | cut -d' ' -f1)"
    merged_parent="$(printf '%s' "$parent_list" | cut -d' ' -f2)"
    # The merge has to have been made on the integration line: its first parent sits on dev/build, its merged
    # parent is the lane. A lane merging the base into itself has it the other way round and keeps needing its own
    # receipt, which is what stops an unreviewed lane from inheriting the base's approval.
    if on_integration_line "$first_parent"; then
      own_paths="$(merge_own_paths "$rev_sha")" || exit 1
      if is_ancestor "$merged_parent" "$first_parent"; then
        # git merge makes no commit for a head it already has; git commit-tree does, and lands no change of that head.
        own_fail="the merged parent ${merged_parent:0:12} of ${rev_sha:0:12} is already in its first parent ${first_parent:0:12}, so the merge lands nothing of that lane and the lane's receipt cannot cover it. Fix: undo the merge and land the change through a lane with its own receipt."
      elif [ -n "$own_paths" ]; then
        own_fail="$(own_content_message "${rev_sha:0:12}" "$own_paths")"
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
          # Judge exactly what the merge lands: its first parent against the merge commit. A range start before the
          # lane base would also count dev/build's own commits, and merge-base..merged misses a merge that takes the
          # lane's copy of a file dev/build changed, or a criss-cross where git picks the base that hides a revert.
          if ! receipt_admits "$file" "$first_parent" "$rev_sha"; then
            [ -n "$ADMIT_REJECTED" ] || admit_fail="${admit_fail:-$ADMIT_REASON}"
            continue
          fi
          printf '%s: APPROVE receipt %s..%s covers merged parent %s of %s (receipt %s%s)\n%s\n' \
            "$PROG" "$r_base" "$r_head" "${merged_parent:0:12}" "${rev_sha:0:12}" "${file##*/}" "$ADMIT_NOTE" "$file"
          return 0
        done
      fi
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
    if [ -n "$base_sha" ] && ! is_ancestor "$r_base" "$base_sha"; then
      base_fail="${base_fail:-$file}"
      continue
    fi
    if [ "$r_verdict" != "APPROVE" ]; then
      verdict_fail="${verdict_fail:-$file}"
      continue
    fi
    if ! receipt_admits "$file" "${base_sha:-$r_base}" "$rev_sha"; then
      if [ -n "$ADMIT_REJECTED" ]; then verdict_fail="${verdict_fail:-$ADMIT_REJECTED}"; else admit_fail="${admit_fail:-$ADMIT_REASON}"; fi
      continue
    fi
    printf '%s: APPROVE receipt %s covers %s..%s (receipt %s%s)\n%s\n' "$PROG" "$r_base" "$r_head" "$rev_sha" "${file##*/}" "$ADMIT_NOTE" "$file"
    return 0
  done

  if [ -n "$verdict_fail" ]; then
    fail "verdict is $(field verdict "$verdict_fail") for $rev_sha, not APPROVE ($verdict_fail)"
  fi
  if [ -n "$admit_fail" ]; then
    fail "$admit_fail"
  fi
  if [ -n "$own_fail" ]; then
    fail "$own_fail"
  fi
  if [ -n "$base_fail" ]; then
    fail "wrong base for $rev_sha: receipt base $(field baseSha "$base_fail") is not on the reviewed line"
  fi
  if [ -n "$cover_fail" ]; then
    fail "range does not cover $rev_sha: receipt $(field baseSha "$cover_fail")..$(field headSha "$cover_fail") stops before it"
  fi
  fail "no receipt for $rev_sha ($RECEIPTS_DIR has none that apply)"
}

# pending_merge: prints the merge commit the index would make now: its tree, with HEAD and the merged heads as parents.
# verify-merge and the hook's verify-report judge that commit, so both see the landing the merge will be.
pending_merge() {
  local -a incoming=() parents=()
  local tree sha
  merged_heads_into incoming
  [ "${#incoming[@]}" -gt 0 ] || fail "no merge in progress: MERGE_HEAD and GITHEAD_* are missing"
  parents=(-p "$(resolve_commit HEAD)")
  for sha in "${incoming[@]}"; do parents+=(-p "$sha"); done
  tree="$(git write-tree)" || fail "cannot write the index tree to check what this merge adds"
  GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-review-receipt}" GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-review-receipt@localhost}" \
    GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-review-receipt}" GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-review-receipt@localhost}" \
    git commit-tree "$tree" "${parents[@]}" -m tmp || fail "cannot build the merge commit to check what it adds"
}

cmd_verify_merge() {
  local -a merged_heads=()
  local merge_head
  if merge_head="$(git rev-parse --verify --quiet MERGE_HEAD)"; then
    merged_heads+=("$merge_head")
  else
    # git deletes MERGE_HEAD before pre-merge-commit and exports GITHEAD_<sha>=<ref> instead.
    local sha
    while IFS= read -r sha; do merged_heads+=("$sha"); done \
      < <(env | sed -n 's/^GITHEAD_\([0-9a-f]\{40,64\}\)=.*/\1/p')
  fi
  [ "${#merged_heads[@]}" -gt 0 ] || fail "no merge in progress: MERGE_HEAD and GITHEAD_* are missing"

  local head_sha merge_base merged tmp=""
  head_sha="$(resolve_commit HEAD)"
  if on_integration_line "$head_sha"; then
    local own_paths
    tmp="$(pending_merge)" || exit 1
    own_paths="$(merge_own_paths "$tmp")" || exit 1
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
  local base="${1:-refs/heads/dev/build}" merge_base
  resolve_commit "$base" >/dev/null
  merge_base="$(git merge-base "$base" HEAD)" || fail "HEAD and $base share no history"
  printf '%s..%s\n' "$merge_base" "$(resolve_commit HEAD)"
}

command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
  record) cmd_record "$@" ;;
  range) cmd_range "$@" ;;
  verify) cmd_verify "$@" ;;
  verify-merge) cmd_verify_merge ;;
  verify-report) cmd_verify_report "$@" ;;
  admit-attack) cmd_admit_attack "$@" ;;
  prereview-brief) cmd_prereview_brief "$@" ;;
  direct-exempt) cmd_direct_exempt "$@" ;;
  export) cmd_export "$@" ;;
  import) cmd_import "$@" ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $command (record|range|verify|verify-merge|verify-report|admit-attack|prereview-brief|direct-exempt|export|import)" ;;
esac
