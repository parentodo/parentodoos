#!/usr/bin/env bash
# run-checks: commit-msg
# run-checks: outside
# run-checks: track both
# COMMIT-MSG: the first line of a commit message is a Conventional Commit, type(scope): description.
# "Revert ..." subjects pass, and so does a "fixup! ", "squash! " or "amend! " prefix of git commit --fixup. A "Merge ..."
# subject does not: the commit-msg hook skips a real merge (MERGE_HEAD is set), so a plain commit named "Merge" is not one.
set -euo pipefail

case "${1:-}" in
  --staged|--all) exit 0 ;;  # green-ok: reads only a commit message, and the README contract has every check accept --staged and --all
  --commit-msg) [ $# -eq 2 ] || { echo "usage: 80-commit-subject.sh --commit-msg <file>" >&2; exit 2; } ;;
  *) echo "usage: 80-commit-subject.sh --staged|--all|--commit-msg <file>" >&2; exit 2 ;;
esac

first="$(sed -n '1p' "$2")"
subject="$first"
while [[ "$subject" =~ ^(fixup|squash|amend)!\  ]]; do subject="${subject#*! }"; done
types='feat|fix|chore|docs|refactor|test|style|perf|ci|build|revert'
if ! grep -qE "^(Revert \"|($types)(\([a-z0-9-]+\))?: .+)" <<<"$subject"; then
  printf 'COMMIT-MSG: the first line "%s" is not in the form type(scope): description at %s:1. Fix: commit again with a first line like "fix(ios): keep the Todo row in place". Types: %s. The (scope) part is optional; when present it holds only lowercase letters, digits and dashes, like (ios) or (fn-fp). A merge commit is named by git merge itself, so do not type "Merge" by hand.\n' \
    "$first" "${2##*/}" "$(printf '%s' "$types" | sed 's/|/, /g')"
  exit 1
fi
