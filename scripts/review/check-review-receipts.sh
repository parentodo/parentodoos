#!/bin/bash -p
# CI / --no-verify fallback: the same review receipt verification as the pre-merge-commit hook.
#   scripts/review/check-review-receipts.sh <base>..<head>
# PARENTODO_REVIEW_RECEIPTS_DIR points at receipts recorded in another checkout.
set -euo pipefail
here="${0%/*}"
[ "$here" != "$0" ] || here=.
# shellcheck source=scripts/build/lib/clean-env.sh
. "$here/../build/lib/clean-env.sh"
clean_env hook "$0" "$@"
# A replace ref would make the walk below and every verdict judge other commits than the ones that land.
export GIT_NO_REPLACE_OBJECTS=1
# The pathspec env vars change what a pathspec such as ":(top)<path>" matches, and so where the legacy cutoff walk lands.
unset GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS
# One git process reads every metadata value; the order it prints is pinned in review-receipt-git-budget.test.js.
# The same batch goes to each child, so a verify or direct-exempt run does not read it again.
GIT_META="$(git rev-parse --path-format=absolute --git-dir --git-common-dir --git-path info/grafts --is-shallow-repository)"
FULL_GIT_META="$GIT_META"
IFS=$'\n' read -r -d '' GIT_DIR_ABS COMMON_DIR grafts shallow_flag <<<"$GIT_META" || true
[ ! -e "$grafts" ] || { echo "check-review-receipts: GRAFTS: $grafts rewrites commit parents, so no landing can be checked, at $grafts:1. Fix: git replace --convert-graft-file, or delete the file." >&2; exit 1; }
if [ "$shallow_flag" = true ]; then
  shallow="${GIT_SHALLOW_FILE:-$(git rev-parse --path-format=absolute --git-path shallow)}"
  echo "check-review-receipts: SHALLOW: $shallow cuts the history, so the range walk misses every landing under the cut, at $shallow:1. Fix: git fetch --unshallow, or unset GIT_SHALLOW_FILE when it names that file." >&2
  exit 1
fi

if [ $# -ne 1 ]; then
  echo "usage: check-review-receipts.sh <base>..<head>" >&2
  exit 2
fi

range="$1"
case "$range" in
  *...*) echo "check-review-receipts: range must be <base>..<head>, not a three-dot range" >&2; exit 2 ;;
  *..*) ;;
  *) echo "check-review-receipts: range must be <base>..<head>" >&2; exit 2 ;;
esac

base="${range%%..*}"
head="${range#*..}"
for rev in "$base" "$head"; do
  git rev-parse --verify --quiet "$rev^{commit}" >/dev/null || { echo "check-review-receipts: unknown revision: $rev" >&2; exit 2; }
done
verify="$here/review-receipt.sh"

REPORT_SINCE=573bf71cd80d0986db6f51cf11491f57a2aa21c2

# Every first-parent commit in A..B landed on this line, as a merge or directly, and each is checked on its own:
# checking only B lets an earlier unreceipted merge through. Each one is verified against its first parent, which
# is exactly what it landed; lane commits under a merge are that merge's receipt's business. A direct commit that
# only touches docs or tests and is no Docs Bot commit needs no receipt, as the written rule and pre-commit have it.
# Through a variable, so a walk that dies stops the check instead of reading as a range with no landings. The loop
# reads it through printf, not a here-string: bash 3.2 writes a here-string to a temp file, and set -e does not stop
# on a loop whose input redirect failed.
landings="$(git rev-list --first-parent --parents --reverse "$base..$head")" || {
  echo "check-review-receipts: WALK: git cannot walk $range (its error is above), so the landings in it cannot be checked, at $range. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the check again." >&2
  exit 1
}
total=0
failed=0
exempted=0
while read -r sha parent second; do
  [ -n "$sha" ] || continue
  total=$((total + 1))
  exempt=""
  if [ -n "$parent" ] && [ -z "$second" ]; then
    if exempt="$(PARENTODO_GIT_META="$FULL_GIT_META" /bin/bash -p "$verify" direct-exempt "$sha" 2>&1 >/dev/null)"; then exempted=$((exempted + 1)); continue; fi
  fi
  report=--report
  if git cat-file -e "$REPORT_SINCE^{commit}" 2>/dev/null; then
    # exit 1 is "not in its history"; any other exit is git failing, which is no answer.
    since=0
    git merge-base --is-ancestor "$sha" "$REPORT_SINCE" || since=$?
    case "$since" in
      0) report="" ;;
      1) ;;
      *) echo "check-review-receipts: ANCESTRY: git cannot tell whether ${sha:0:12} is in the history of REPORT_SINCE ${REPORT_SINCE:0:12} (git exit $since, its error is above), so the check for that landing cannot be chosen, at $sha. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the check again." >&2
        exit 1 ;;
    esac
  fi
  if ! err="$(PARENTODO_GIT_META="$FULL_GIT_META" /bin/bash -p "$verify" verify ${report:+"$report"} ${parent:+--base "$parent" --range-base "$base"} "$sha" 2>&1 >/dev/null)"; then
    [ -z "$exempt" ] || err="$err"$'\n'"not exempt as a direct commit: ${exempt#review-receipt: }"
    failed=$((failed + 1))
    printf 'check-review-receipts: %s %s\n%s\n' "${sha:0:12}" "$(git log -1 --format=%s "$sha")" "$(printf '%s\n' "$err" | sed 's/^/  /')" >&2
  fi
done < <(printf '%s\n' "$landings")

if [ "$failed" -gt 0 ]; then
  echo "check-review-receipts: $failed of $total landings have no covering APPROVE receipt" >&2
  exit 1
fi
echo "check-review-receipts: all $total landings in $range are covered ($exempted direct docs/tests commits need no receipt)"
