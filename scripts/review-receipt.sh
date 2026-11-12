#!/usr/bin/env bash
# Independent review receipts: a merge is impossible without an APPROVE receipt.
#
#   record --range <base>..<head> --reviewer <name> --verdict <APPROVE|REQUEST_CHANGES> \
#          --report <path> [--allow-non-head]
#   verify [--base <sha>] [<rev>]   # default rev: HEAD
#   verify-merge                    # verifies merge-base(HEAD, MERGE_HEAD)..MERGE_HEAD
#
# Receipts live in <git-common-dir>/parentodo-review-receipts/<head-sha>.json, so every
# worktree of a clone sees them. PARENTODO_REVIEW_RECEIPTS_DIR overrides that location
# for CI checkouts that carry receipts from another job.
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

is_ancestor() { git merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

field() { sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" "$2" | head -n 1; }

json_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

cmd_record() {
  local range="" reviewer="" verdict="" report="" allow_non_head=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --range) [ $# -ge 2 ] || fail "--range needs a value"; range="$2"; shift 2 ;;
      --reviewer) [ $# -ge 2 ] || fail "--reviewer needs a value"; reviewer="$2"; shift 2 ;;
      --verdict) [ $# -ge 2 ] || fail "--verdict needs a value"; verdict="$2"; shift 2 ;;
      --report) [ $# -ge 2 ] || fail "--report needs a value"; report="$2"; shift 2 ;;
      --allow-non-head) allow_non_head=1; shift ;;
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

  mkdir -p "$RECEIPTS_DIR"
  local out="$RECEIPTS_DIR/$head_sha.json" tmp
  tmp="$out.tmp.$$"
  cat >"$tmp" <<EOF
{
  "baseSha": "$base_sha",
  "headSha": "$head_sha",
  "range": "$base_sha..$head_sha",
  "reviewer": "$(json_escape "$reviewer")",
  "verdict": "$verdict",
  "reportPath": "$(json_escape "$report")",
  "recordedAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
  mv "$tmp" "$out"
  printf '%s: recorded %s receipt for %s (%s)\n' "$PROG" "$verdict" "$head_sha" "$out"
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

  local -a receipts=()
  if [ -d "$RECEIPTS_DIR" ]; then
    while IFS= read -r -d '' file; do receipts+=("$file"); done \
      < <(find "$RECEIPTS_DIR" -maxdepth 1 -name '*.json' -print0 2>/dev/null)
  fi
  [ "${#receipts[@]}" -gt 0 ] || fail "no receipt for $rev_sha ($RECEIPTS_DIR has none)"

  local file r_base r_head r_verdict base_fail="" cover_fail="" verdict_fail=""
  for file in "${receipts[@]}"; do
    r_base="$(field baseSha "$file")"
    r_head="$(field headSha "$file")"
    r_verdict="$(field verdict "$file")"
    [ -n "$r_base" ] && [ -n "$r_head" ] || fail "malformed receipt: $file"
    if ! is_ancestor "$r_base" "$rev_sha"; then
      base_fail="${base_fail:-$file}"
      continue
    fi
    if ! is_ancestor "$rev_sha" "$r_head"; then
      cover_fail="${cover_fail:-$file}"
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
    printf '%s: APPROVE receipt %s covers %s..%s\n' "$PROG" "$r_base" "$r_head" "$rev_sha"
    return 0
  done

  if [ -n "$verdict_fail" ]; then
    fail "verdict is $(field verdict "$verdict_fail") for $rev_sha, not APPROVE ($verdict_fail)"
  fi
  if [ -n "$cover_fail" ]; then
    fail "range does not cover $rev_sha: receipt $(field baseSha "$cover_fail")..$(field headSha "$cover_fail") stops before it"
  fi
  if [ -n "$base_fail" ]; then
    fail "wrong base for $rev_sha: receipt base $(field baseSha "$base_fail") is not on the reviewed line"
  fi
  fail "no receipt for $rev_sha ($RECEIPTS_DIR has none that apply)"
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
  for rev in "${targets[@]}"; do cmd_verify_report_one "$rev"; done
}

cmd_verify_report_one() {
  local rev="${1:-HEAD}" rev_sha file report_path
  rev_sha="$(resolve_commit "$rev")"
  local covering=""
  for file in "$RECEIPTS_DIR"/*.json; do
    [ -f "$file" ] || continue
    if [ "$(field headSha "$file")" = "$rev_sha" ] && [ "$(field verdict "$file")" = "APPROVE" ]; then covering="$file"; break; fi
  done
  [ -n "$covering" ] || fail "no APPROVE receipt names $rev_sha, so its report cannot be checked"
  report_path="$(field reportPath "$covering")"
  [ -f "$report_path" ] || fail "the receipt names $report_path but that file does not exist; the review evidence is gone"
  grep -q 'DONE-VERIFIED' "$report_path" \
    || fail "$report_path has no DONE-VERIFIED section; the lane has not stated what it proved and what it did not"
  grep -qaE 'Test run with [0-9]+ tests?|Executed [0-9]+ tests?' "$report_path" \
    || fail "$report_path carries no 'Test run with N tests' or 'Executed N tests' line; a green claim without a count proves nothing"
  if grep -qaE '(Test run with|Executed) 0 tests?' "$report_path"; then
    fail "$report_path only reports zero executed tests; the selector matched nothing"
  fi
  printf '%s: report %s covers %s (DONE-VERIFIED + executed count present)\n' "$PROG" "$report_path" "$rev_sha"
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

  local head_sha merge_base merged
  head_sha="$(resolve_commit HEAD)"
  for merged in "${merged_heads[@]}"; do
    merge_base="$(git merge-base "$head_sha" "$merged")" || fail "HEAD and $merged share no history"
    cmd_verify --base "$merge_base" "$merged"
  done
}

command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
  record) cmd_record "$@" ;;
  verify) cmd_verify "$@" ;;
  verify-merge) cmd_verify_merge ;;
  verify-report) cmd_verify_report "$@" ;;
  ""|-h|--help) usage ;;
  *) fail "unknown command: $command (record|verify|verify-merge)" ;;
esac
