#!/usr/bin/env bash
# run-checks: push-range
# run-checks: tree
# run-checks: toolchain swiftlint version
# SwiftLint --strict on the app sources (the paths .swiftlint.yml includes). --staged lints the staged files, --all every tracked one.
# A staged parentodo-ios/.swiftlint.yml, a staged copy of this check, of a script it runs or of the select helper changes
# the result for every file, so --staged then lints every tracked one too.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

paths=('parentodo-ios/Parentodo/Sources/*.swift')
# The list goes through a variable so that a git failure stops the check instead of reading as "no files".
case "${1:-}" in
  --staged)
    source scripts/verify/lib/select.sh
    # select_staged adds this check's own paths; a selected path that is no app source is one of them or the rule file.
    select_staged SWIFTLINT -- "${paths[@]}" parentodo-ios/.swiftlint.yml
    rules=""
    for f in "${SELECTED[@]}"; do
      case "$f" in parentodo-ios/Parentodo/Sources/*.swift) ;; *) rules="$f" ;; esac
    done
    if [ -n "$rules" ]; then list="$(git -c core.quotePath=false ls-files -- "${paths[@]}")"
    else
      select_staged SWIFTLINT --present -- "${paths[@]}"
      list="$(printf '%s\n' "${SELECTED[@]}")"
    fi ;;
  --all) list="$(git -c core.quotePath=false ls-files -- "${paths[@]}")" ;;
  *) echo "usage: 10-swiftlint.sh --staged|--all" >&2; exit 2 ;;
esac
# --all, or a changed rule file, with no tracked Swift file: a lint of nothing must not read as a pass.
if [ -z "$list" ]; then
  echo "SWIFTLINT: no tracked Swift file under parentodo-ios/Parentodo/Sources, so nothing was linted, at parentodo-ios/.swiftlint.yml:1. Fix: restore the app sources (git checkout dev/build -- parentodo-ios/Parentodo/Sources), or change the path list of this check if they moved."
  exit 1
fi
files=()
while IFS= read -r f; do files+=("${f#parentodo-ios/}"); done <<<"$list"

if ! command -v swiftlint >/dev/null 2>&1; then
  echo "SWIFTLINT: the swiftlint tool is not installed, so ${#files[@]} Swift file(s) cannot be checked, at parentodo-ios/.swiftlint.yml:1. Fix: brew install swiftlint, or run: make setup INSTALL=1"
  exit 1
fi

cd parentodo-ios
status=0
output="$(swiftlint lint --config .swiftlint.yml --strict --quiet --force-exclude -- "${files[@]}" 2>&1)" || status=$?
if [ "$status" -ne 0 ]; then
  case "$output" in "Error: No lintable files found at paths: "*) [ "$(printf '%s\n' "$output" | wc -l)" -eq 1 ] && exit 0 ;; esac  # green-ok: git named at least one file, so this one line means .swiftlint.yml excludes every one of them (the generated DSColor.swift)
  root="$(pwd -P)/"
  printf '%s\n' "$output" | LC_ALL=C root="$root" awk 'BEGIN { root = ENVIRON["root"] }
    /: (error|warning): / {
      split($0, head, ": (error|warning): ")
      where = head[1]; sub(/:[0-9]+$/, "", where)
      if (index(where, root) == 1) where = substr(where, length(root) + 1)
      what = substr($0, length(head[1]) + 1); sub(/^: (error|warning): /, "", what)
      printf "SWIFTLINT: %s at parentodo-ios/%s. Fix: change the code on that line until the rule passes. Do not add a swiftlint:disable comment.\n", what, where
      found = 1; next
    }
    { print }
    END { if (!found) print "SWIFTLINT: swiftlint failed without naming a line at parentodo-ios/.swiftlint.yml:1. Fix: run swiftlint lint in parentodo-ios with the flags of this check and read its output." }'
  exit 1
fi
