#!/bin/bash -p
# CI / --no-verify fallback: the same review receipt verification as the pre-merge-commit hook.
#   scripts/review/check-review-receipts.sh [--explain] <base>..<head>
# It stops at the first landing with no covering receipt; --explain checks every landing and lists each reason.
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
# The same batch goes to review-receipt.sh, so it does not read it again.
GIT_META="$(git rev-parse --path-format=absolute --git-dir --git-common-dir --git-path info/grafts --is-shallow-repository)"
FULL_GIT_META="$GIT_META"
IFS=$'\n' read -r -d '' GIT_DIR_ABS COMMON_DIR grafts shallow_flag <<<"$GIT_META" || true
[ ! -e "$grafts" ] || { echo "check-review-receipts: GRAFTS: $grafts rewrites commit parents, so no landing can be checked, at $grafts:1. Fix: git replace --convert-graft-file, or delete the file." >&2; exit 1; }
if [ "$shallow_flag" = true ]; then
  shallow="${GIT_SHALLOW_FILE:-$(git rev-parse --path-format=absolute --git-path shallow)}"
  echo "check-review-receipts: SHALLOW: $shallow cuts the history, so the range walk misses every landing under the cut, at $shallow:1. Fix: git fetch --unshallow, or unset GIT_SHALLOW_FILE when it names that file." >&2
  exit 1
fi

explain=""
if [ "${1:-}" = --explain ]; then explain=--explain; shift; fi
if [ $# -ne 1 ]; then
  echo "usage: check-review-receipts.sh [--explain] <base>..<head>" >&2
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

PARENTODO_GIT_META="$FULL_GIT_META" exec /bin/bash -p "$verify" verify-range --report-since "$REPORT_SINCE" ${explain:+"$explain"} "$range"
