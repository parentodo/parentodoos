#!/usr/bin/env bash
# run-checks: commit-msg
# COMMIT-MSG: the first line of a commit message is a Conventional Commit, type(scope): description.
# "Merge ..." and "Revert ..." subjects pass, and so does a "fixup! ", "squash! " or "amend! " prefix of git commit --fixup.
set -euo pipefail

case "${1:-}" in
  --staged|--all) exit 0 ;;
  --commit-msg) [ $# -eq 2 ] || { echo "usage: 80-commit-subject.sh --commit-msg <file>" >&2; exit 2; } ;;
  *) echo "usage: 80-commit-subject.sh --staged|--all|--commit-msg <file>" >&2; exit 2 ;;
esac

first="$(sed -n '1p' "$2")"
subject="$first"
while [[ "$subject" =~ ^(fixup|squash|amend)!\  ]]; do subject="${subject#*! }"; done
types='feat|fix|chore|docs|refactor|test|style|perf|ci|build|revert'
if ! printf '%s\n' "$subject" | grep -qE "^(Merge |Revert \"|($types)(\([a-z0-9-]+\))?: .+)"; then
  printf 'COMMIT-MSG: the first line "%s" is not in the form type(scope): description at %s:1. Fix: commit again with a first line like "fix(ios): keep the Todo row in place". Types: %s. The (scope) part is optional.\n' \
    "$first" "${2##*/}" "$(printf '%s' "$types" | sed 's/|/, /g')"
  exit 1
fi
