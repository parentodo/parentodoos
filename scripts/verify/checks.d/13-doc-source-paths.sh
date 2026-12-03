#!/usr/bin/env bash
# run-checks: tree
# run-checks: track both
# A Markdown file may only name Swift source paths that exist (check-doc-source-paths.sh).
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    source scripts/verify/lib/select.sh
    select_staged DOC-PATH -- '*.md' 'parentodo-ios/Parentodo/Sources/*.swift' ;;
  --all) ;;
  *) echo "usage: 13-doc-source-paths.sh --staged|--all" >&2; exit 2 ;;
esac

status=0
output="$(scripts/verify/check-doc-source-paths.sh 2>&1)" || status=$?
if [ "$status" -ne 0 ]; then
  printf '%s\n' "$output" | LC_ALL=C awk '
    /: error: \[DOC_PATH\] / {
      doc = $0; sub(/: error: .*/, "", doc)
      path = $0; sub(/.*\[DOC_PATH\] ./, "", path); sub(/. does not exist\.$/, "", path)
      printf "DOC-PATH: the document names a source file that does not exist (%s) at %s:1. Fix: search the document for that path, then write the new path of the file or delete the reference.\n", path, doc
      judged = 1; next
    }
    /\[DOC_PATH\] / { next }
    { stopped = stopped (stopped == "" ? "" : "; ") $0 }
    END {
      if (stopped != "" || !judged) printf "DOC-PATH: the scan stopped before it judged every document (%s) at scripts/verify/check-doc-source-paths.sh:1. Fix: run scripts/verify/check-doc-source-paths.sh by hand and repair what it names (git must list the Markdown files, and each of them must be readable), then run this check again.\n", (stopped == "" ? "it printed no reason" : stopped)
    }'
  exit 1
fi
