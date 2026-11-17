#!/usr/bin/env bash
# Review receipts: a merge is impossible without an APPROVE receipt.
#
#   record --range <base>..<head> --reviewer <name> --verdict <APPROVE|REQUEST_CHANGES> \
#          --report <path> [--evidence <path>] [--allow-non-head] [--self]
#   verify [--base <sha>] [<rev>]   # default rev: HEAD
#   verify-merge                    # verifies merge-base(HEAD, MERGE_HEAD)..MERGE_HEAD and, on dev/build, HEAD..merge
#   verify-report <rev>             # review report, and lane report when recorded
#   direct-exempt <rev>             # a direct docs/tests commit that needs no receipt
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

SPLIT_CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../verify/check-split-equivalence.js"

is_ancestor() { git merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" "$2" | head -n 1; }

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

is_test_path() {
  case "$1" in
    parentodo-ios/ParentodoTests/*|parentodo-ios/ParentodoUITests/*|functions/test/*|scripts/*.test.js) return 0 ;;
  esac
  return 1
}

# AGENTS.md and CLAUDE.md define this gate and agent behavior wherever they sit, so no lane approves them itself.
# docs/ is an allowlist with carve-outs: agent skill configuration (docs/agents), editor config (docs/.obsidian),
# and anything named skills/ or hooks/, which Claude Code can run.
is_self_path() {
  case "${1##*/}" in AGENTS.md|CLAUDE.md) return 1 ;; esac
  is_test_path "$1" && return 0
  case "$1" in
    docs/.obsidian/*|docs/agents/*|*/skills/*|*/hooks/*|*/.claude/*|*/.agents/*) return 1 ;;
    docs/*) return 0 ;;
  esac
  return 1
}

# True when <from>..<to> touches only docs/tests and drops no test or test file (--no-renames shows a rename as a delete). Sets SELF_REASON when it does not.
SELF_REASON=""
self_eligible() {
  local from="$1" to="$2" meta path any=0 touches_tests=0 bad="" out old_mode new_mode
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path
    any=1
    read -r old_mode new_mode _ _ status <<<"${meta#:}"
    if [ "$old_mode" = 160000 ] || [ "$new_mode" = 160000 ]; then
      bad="$bad  $path (submodule)"$'\n'
    elif [ "$status" = D ] && is_test_path "$path"; then
      bad="$bad  $path (test file deleted or renamed)"$'\n'
    elif ! is_self_path "$path"; then
      bad="$bad  $path"$'\n'
    elif is_test_path "$path"; then
      touches_tests=1
    fi
  done < <(git -c core.quotePath=false diff --raw -z --no-renames "$from" "$to")
  if [ "$any" -eq 0 ]; then
    SELF_REASON="independent receipt is required: $from..$to changes no files, so there is nothing a self receipt can cover"
    return 1
  fi
  if [ -n "$bad" ]; then
    SELF_REASON="independent receipt is required: $from..$to changes files that are not docs or tests:"$'\n'"$bad"
    return 1
  fi
  if [ "$touches_tests" -eq 1 ]; then
    command -v node >/dev/null 2>&1 || { SELF_REASON="independent receipt is required: node is missing, so removed tests cannot be ruled out"; return 1; }
    if ! out="$(node "$SPLIT_CHECK" "$from" "$to" 2>&1)"; then
      SELF_REASON="independent receipt is required: $from..$to removes or renames tests:"$'\n'"$out"
      return 1
    fi
  fi
  return 0
}

# The merge direction that needs a receipt of its own: the first parent sits on dev/build (or there is no dev/build),
# i.e. the integration line takes a lane. A lane merging dev/build into itself is the other direction.
on_integration_line() {
  local integ
  integ="$(git rev-parse --verify --quiet dev/build 2>/dev/null || true)"
  [ -z "$integ" ] || is_ancestor "$1" "$integ"
}

# Paths where a merge commit holds content that neither parent had: an added or removed line in every parent's column
# (a conflict resolution that only keeps lines from the sides shows none), a binary, or a mode-only change.
merge_own_paths() {
  local parents
  parents="$(git rev-list --parents -n 1 "$1" | wc -w | tr -d ' ')"
  git -c core.quotePath=false diff-tree -p --cc --no-commit-id "$1" | LC_ALL=C awk -v n="$((parents - 1))" '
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
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

cmd_record() {
  local range="" reviewer="" verdict="" report="" evidence="" allow_non_head=0 self=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --range) [ $# -ge 2 ] || fail "--range needs a value"; range="$2"; shift 2 ;;
      --reviewer) [ $# -ge 2 ] || fail "--reviewer needs a value"; reviewer="$2"; shift 2 ;;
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
  if ! is_ancestor "$base_sha" "$head_sha"; then
    fail "base $base_sha is not an ancestor of head $head_sha: record the range your reviewer actually read, i.e. --range \$(git merge-base <base> HEAD)..HEAD, or merge the base into this worktree first"
  fi

  local kind=independent suffix=""
  if [ "$self" -eq 1 ]; then
    kind=self
    suffix=".self"
    if [ "$verdict" = "APPROVE" ]; then self_eligible "$base_sha" "$head_sha" || fail "$SELF_REASON"; fi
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
    printf '  "kind": "%s",\n' "$kind"
    printf '  "verdict": "%s",\n' "$verdict"
    printf '  "reportPath": "%s",\n' "$(json_escape "$report")"
    [ -z "$evidence" ] || printf '  "laneReportPath": "%s",\n' "$(json_escape "$evidence")"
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
      -*) fail "unknown argument: $1" ;;
      *) rev="$1"; shift ;;
    esac
  done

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

# The receipts that can cover rev: the head contains rev's merged parent (or rev itself when it is no merge) and the
# base is in rev's history. Both cover paths need both, and check them again. Receipts naming no commit are kept so
# the checks below judge them as before. Fails, listing nothing, when any receipt is empty, unreadable, lacks a base or
# head, or holds an unclosed string: the full scan calls such a receipt malformed, and skipping it here would accept
# what that scan refuses. A fixed number of processes, however many receipts there are.
covering_candidates() {
  local rev="$1" anchor parsed commits
  shift
  anchor="$(git rev-parse --verify --quiet "$rev^2" || printf '%s' "$rev")"
  parsed="$(LC_ALL=C awk '
    function out() { if (f != "") { if (b == "" || h == "") bad = 1; print f "\t" b "\t" h } }
    function value(key,   s) { s = $0; sub(".*\"" key "\": *\"", "", s); if (s !~ /"/) bad = 1; sub(/".*/, "", s); return s }
    FNR == 1 { out(); f = FILENAME; b = ""; h = "" }
    /": *"/ && !/": *"[^"]*"/ { bad = 1 }
    b == "" && /"baseSha": *"/ { b = value("baseSha") }
    h == "" && /"headSha": *"/ { h = value("headSha") }
    END { out(); exit bad }' "$@")" || return 1
  [ "$(printf '%s\n' "$parsed" | wc -l | tr -d ' ')" -eq $# ] || return 1
  commits="$(printf '%s\n' "$parsed" | cut -f2,3 | tr '\t' '\n' | sed '/^$/d' | sort -u \
    | git cat-file --batch-check='%(objectname) %(objecttype)' | awk '$2 == "commit" { print $1 }')"
  # Each input starts with a label line, so an empty one still counts as a part.
  LC_ALL=C awk -F'\t' '
    FNR == 1 { part++; next }
    part == 1 { commit[$0] = 1; next }
    part == 2 { below[$0] = 1; next }
    part == 3 { history[$0] = 1; next }
    part == 4 { base[$1] = $2; head[$1] = $3; next }
    (!commit[head[$0]] || below[head[$0]]) && (!commit[base[$0]] || history[base[$0]]) { print }' \
    <(echo commits; printf '%s\n' "$commits") \
    <(echo descendants; printf '%s\n' "$anchor"
      [ -z "$commits" ] || { printf '^%s\n' "$anchor"; printf '%s\n' "$commits"; } | git rev-list --ancestry-path --stdin) \
    <(echo history; git rev-list "$rev") \
    <(echo receipts; printf '%s\n' "$parsed") \
    <(echo files; printf '%s\n' "$@")
}

verify_with() {
  local rev_sha="$1" base_sha="$2" file
  shift 2
  local -a found=("$@") receipts=()
  # Independent receipts first, so a self receipt is only consulted when none of them applies.
  for file in "${found[@]}"; do if ! is_self_receipt "$file"; then receipts+=("$file"); fi; done
  for file in "${found[@]}"; do if is_self_receipt "$file"; then receipts+=("$file"); fi; done

  local r_base r_head r_verdict base_fail="" cover_fail="" verdict_fail="" self_fail="" own_fail="" rejected=""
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
      own_paths="$(merge_own_paths "$rev_sha")"
      if [ -n "$own_paths" ]; then
        own_fail="$(own_content_message "${rev_sha:0:12}" "$own_paths")"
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
      fi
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
    fail "wrong base for $rev_sha: receipt base $(field baseSha "$base_fail") is not on the reviewed line"
  fi
  if [ -n "$cover_fail" ]; then
    fail "range does not cover $rev_sha: receipt $(field baseSha "$cover_fail")..$(field headSha "$cover_fail") stops before it"
  fi
  fail "no receipt for $rev_sha ($RECEIPTS_DIR has none that apply)"
}

# The written rule asks receipts of merges and of Docs Bot commits pulled from origin. A commit made directly on the
# integration line that only touches what a self receipt may cover (self_eligible on parent..commit) needs none, as
# the pre-commit hook lets it land; a Docs Bot commit still needs the puller's self receipt, and code needs a review.
DOCS_BOT_EMAIL=bot@parentodo.local
cmd_direct_exempt() {
  [ $# -eq 1 ] || fail "direct-exempt needs <rev>"
  local rev_sha parents author
  rev_sha="$(resolve_commit "$1")"
  read -r -a parents <<<"$(git rev-list --parents -n 1 "$rev_sha")"
  [ "${#parents[@]}" -eq 2 ] || fail "${rev_sha:0:12} is not a commit with one parent, so it is no direct commit"
  author="$(git log -1 --format='%an <%ae>' "$rev_sha")"
  case "$author" in
    *"Docs Bot"*|*"<$DOCS_BOT_EMAIL>") fail "${rev_sha:0:12} is a Docs Bot commit ($author); the puller's self receipt has to cover it" ;;
  esac
  # Name the commit, not parent..commit: the parent is another landing a range report must not seem to blame.
  self_eligible "${parents[1]}" "$rev_sha" || fail "${SELF_REASON//"${parents[1]}..$rev_sha"/${rev_sha:0:12}}"
  printf '%s: direct commit %s only touches docs or tests and needs no receipt\n' "$PROG" "${rev_sha:0:12}"
}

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
  local rev="${1:-HEAD}" landing_from="${2:-}" rev_sha file report_path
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
      if self_eligible "${landing_from:-$(field baseSha "$file")}" "$rev_sha"; then covering="$file"; break; fi
      self_fail="${self_fail:-$SELF_REASON}"
    done
  fi
  [ -n "$covering" ] || [ -z "$self_fail" ] || fail "$self_fail"
  [ -n "$covering" ] || fail "no APPROVE receipt names $rev_sha, so its report cannot be checked"
  report_path="$(field reportPath "$covering")"
  [ -f "$report_path" ] || fail "the receipt names $report_path but that file does not exist; the review evidence is gone"
  if [ "$(wc -l <"$report_path")" -lt 5 ]; then
    fail "$report_path is under five lines; a review that short cannot name what it read"
  fi
  grep -qaE 'APPROVE|approve|APPROVED' "$report_path" \
    || fail "$report_path carries no approval line; the receipt says APPROVE but the report does not"
  local lane_path
  lane_path="$(field laneReportPath "$covering")"
  if is_self_receipt "$covering"; then
    [ -z "$lane_path" ] || [ -f "$lane_path" ] || fail "the receipt names lane report $lane_path but that file does not exist; the lane evidence is gone"
  elif [ -z "$lane_path" ]; then
    printf '%s: warning: %s has no laneReportPath; the lane evidence is unverified (legacy receipt)\n' \
      "$PROG" "$covering" >&2
  else
    [ -f "$lane_path" ] || fail "the receipt names lane report $lane_path but that file does not exist; the lane evidence is gone"
    grep -qa 'DONE-VERIFIED' "$lane_path" \
      || fail "$lane_path has no DONE-VERIFIED section; the lane has not reported its proof"
    grep -qaE 'Test run with [1-9][0-9]* tests?|Executed [1-9][0-9]* tests?' "$lane_path" \
      || fail "$lane_path has no 'Test run with N tests' or 'Executed N tests' line with N>0; a green claim without a count proves nothing"
    local lane_count
    lane_count="$(grep -aoE 'Test run with [1-9][0-9]* tests?|Executed [1-9][0-9]* tests?' "$lane_path" | head -n 1)"
    printf '%s: lane report %s carries DONE-VERIFIED: %s\n' "$PROG" "$lane_path" "$lane_count"
  fi
  printf '%s: review report %s covers %s\n' "$PROG" "$report_path" "$rev_sha"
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

command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
  record) cmd_record "$@" ;;
  verify) cmd_verify "$@" ;;
  verify-merge) cmd_verify_merge ;;
  verify-report) cmd_verify_report "$@" ;;
  direct-exempt) cmd_direct_exempt "$@" ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $command (record|verify|verify-merge|verify-report|direct-exempt)" ;;
esac
