#!/usr/bin/env bash
# Sourced by review-receipt.sh: verify-range, the landing loop of check-review-receipts.sh in one process. Its messages
# carry that script's label. A landing in the history of --report-since (that script's REPORT_SINCE pin) is verified
# without --report.

# Every first-parent commit in A..B landed on this line, as a merge or directly, and each is checked on its own:
# checking only B lets an earlier unreceipted merge through. Each one is verified against its first parent, which
# is exactly what it landed; lane commits under a merge are that merge's receipt's business. A direct commit that
# only touches docs or tests and is no Docs Bot commit needs no receipt, as the written rule and pre-commit have it.
# Each landing runs in a subshell with errexit set, so fail and set -e end that landing as a process of its own would,
# and the loop goes on. The subshell is a plain assignment: inside if, || or && bash ignores errexit in all of it.
cmd_verify_range() {
  local explain=0 range base base_sha landings sha parent second all=0 total=0 failed=0 exempted=0 exempt report
  local since since_known="" err rc REPORT_SINCE=""
  if [ "${1:-}" = --report-since ] && [ $# -ge 2 ]; then REPORT_SINCE="$2"; shift 2; fi
  if [ "${1:-}" = --explain ]; then explain=1; shift; fi
  [ $# -eq 1 ] && [ -n "$REPORT_SINCE" ] || fail "verify-range needs --report-since <sha> [--explain] <base>..<head>"
  range="$1"
  base="${range%%..*}"
  # Through a variable, so a walk that dies stops the check instead of reading as a range with no landings. The loop
  # reads it through printf, not a here-string: bash 3.2 writes a here-string to a temp file, and set -e does not stop
  # on a loop whose input redirect failed.
  landings="$(git rev-list --first-parent --parents --reverse "$range")" || {
    echo "check-review-receipts: WALK: git cannot walk $range (its error is above), so the landings in it cannot be checked, at $range. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the check again." >&2
    exit 1
  }
  [ -z "$landings" ] || all="$(printf '%s\n' "$landings" | wc -l | tr -d ' ')"
  base_sha="$(resolve_commit "$base")"
  # shellcheck disable=SC2086
  anc_q_build $landings "$base_sha"
  anc_pivot "$base_sha"
  if git cat-file -e "$REPORT_SINCE^{commit}" 2>/dev/null; then
    since_known=1
    anc_pivot "$REPORT_SINCE"
  fi
  while read -r sha parent second; do
    [ -n "$sha" ] || continue
    total=$((total + 1))
    exempt=""
    if [ -n "$parent" ] && [ -z "$second" ]; then
      set +e
      exempt="$(set -e; cmd_direct_exempt "$sha" 2>&1 >/dev/null)"
      rc=$?
      set -e
      if [ "$rc" -eq 0 ]; then exempted=$((exempted + 1)); continue; fi
    fi
    report=--report
    if [ -n "$since_known" ]; then
      # exit 1 is "not in its history"; any other exit is git failing, which is no answer.
      if anc_from_pivot "$sha" "$REPORT_SINCE"; then
        since="$ANC_RC"
      else
        since=0
        git merge-base --is-ancestor "$sha" "$REPORT_SINCE" || since=$?
      fi
      case "$since" in
        0) report="" ;;
        1) ;;
        *) echo "check-review-receipts: ANCESTRY: git cannot tell whether ${sha:0:12} is in the history of REPORT_SINCE ${REPORT_SINCE:0:12} (git exit $since, its error is above), so the check for that landing cannot be chosen, at $sha. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the check again." >&2
          exit 1 ;;
      esac
    fi
    set +e
    err="$(set -e; cmd_verify ${report:+"$report"} ${parent:+--base "$parent" --range-base "$base"} "$sha" 2>&1 >/dev/null)"
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
      [ -z "$exempt" ] || err="$err"$'\n'"not exempt as a direct commit: ${exempt#review-receipt: }"
      failed=$((failed + 1))
      printf 'check-review-receipts: %s %s\n%s\n' "${sha:0:12}" "$(git log -1 --format=%s "$sha")" "$(printf '%s\n' "$err" | sed 's/^/  /')" >&2
      [ "$explain" -eq 1 ] || break
    fi
  done < <(printf '%s\n' "$landings")

  if [ "$failed" -gt 0 ]; then
    echo "check-review-receipts: $failed of $total landings have no covering APPROVE receipt" >&2
    if [ "$total" -lt "$all" ]; then
      echo "check-review-receipts: stopped at the first failing landing; $((all - total)) more landings in $range were not checked. Run with --explain to check every landing." >&2
    fi
    exit 1
  fi
  echo "check-review-receipts: all $total landings in $range are covered ($exempted direct docs/tests commits need no receipt)"
}
