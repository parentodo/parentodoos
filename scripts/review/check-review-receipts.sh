#!/usr/bin/env bash
# CI / --no-verify fallback: the same review receipt verification as the pre-merge-commit hook.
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
exec bash "$(dirname "$0")/review-receipt.sh" verify --base "$base" "$head"
