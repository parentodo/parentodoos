#!/usr/bin/env bash
# CI / --no-verify fallback: the same review receipt verification as the pre-merge-commit hook, report rules included.
#   scripts/review/check-review-receipts.sh <base>..<head>
# PARENTODO_REVIEW_RECEIPTS_DIR points at receipts recorded in another checkout.
set -euo pipefail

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
verify="$(dirname "$0")/review-receipt.sh"

# Every first-parent commit in A..B landed on this line, as a merge or directly, and each is checked on its own:
# checking only B lets an earlier unreceipted merge through. Each one is verified against its first parent, which
# is exactly what it landed; lane commits under a merge are that merge's receipt's business. A direct commit that
# only touches docs or tests and is no Docs Bot commit needs no receipt, as the written rule and pre-commit have it.
# --reports judges the covering receipt's format, review report and lane report with receipt_evidence_rule, the
# function verify-report runs in pre-merge-commit, so a fast-forward, a --no-verify merge and a push meet the same rules.
total=0
failed=0
exempted=0
while read -r sha parent second; do
  total=$((total + 1))
  exempt=""
  if [ -n "$parent" ] && [ -z "$second" ]; then
    if exempt="$(bash "$verify" direct-exempt "$sha" 2>&1 >/dev/null)"; then exempted=$((exempted + 1)); continue; fi
  fi
  if ! err="$(bash "$verify" verify --reports ${parent:+--base "$parent"} "$sha" 2>&1 >/dev/null)"; then
    [ -z "$exempt" ] || err="$err"$'\n'"not exempt as a direct commit: ${exempt#review-receipt: }"
    failed=$((failed + 1))
    printf 'check-review-receipts: %s %s\n%s\n' "${sha:0:12}" "$(git log -1 --format=%s "$sha")" "$(printf '%s\n' "$err" | sed 's/^/  /')" >&2
  fi
done < <(git rev-list --first-parent --parents --reverse "$base..$head")

if [ "$failed" -gt 0 ]; then
  echo "check-review-receipts: $failed of $total landings have no covering APPROVE receipt whose reports pass" >&2
  exit 1
fi
echo "check-review-receipts: all $total landings in $range are covered ($exempted direct docs/tests commits need no receipt)"
