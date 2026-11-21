#!/usr/bin/env bash
# A Markdown file may only name Swift source paths that exist (check-doc-source-paths.sh).
set -euo pipefail
cd "$(dirname "$0")/../../.."

case "${1:-}" in
  --staged)
    # A doc edit can add a dangling path, and a deleted or renamed source file can leave one behind.
    [ -n "$(git diff --cached --name-only -- '*.md')$(git diff --cached --name-only --diff-filter=DR -- 'parentodo-ios/Parentodo/Sources/*.swift')" ] || exit 0 ;;
  --all) ;;
  *) echo "usage: 13-doc-source-paths.sh --staged|--all" >&2; exit 2 ;;
esac

status=0
output="$(scripts/verify/check-doc-source-paths.sh 2>&1)" || status=$?
[ "$status" -ne 0 ] || exit 0
printf '%s\n' "$output" | LC_ALL=C awk '
  /: error: \[DOC_PATH\] / {
    doc = $0; sub(/: error: .*/, "", doc)
    path = $0; sub(/.*\[DOC_PATH\] ./, "", path); sub(/. does not exist\.$/, "", path)
    printf "DOC-PATH: the document names a source file that does not exist (%s) at %s:1. Fix: search the document for that path, then write the new path of the file or delete the reference.\n", path, doc
  }'
exit 1
