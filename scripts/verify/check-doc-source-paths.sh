#!/usr/bin/env bash
# Historical records are exempt by docs/AGENTS.md: they describe past state.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PREFIX="parentodo-ios/Parentodo/Sources/"
cd "$REPO_ROOT"

dangling=0
while IFS= read -r doc; do
    [ -f "$doc" ] || continue
    while IFS= read -r path; do
        [ -z "$path" ] && continue
        if [ ! -f "$path" ]; then
            echo "$doc: error: [DOC_PATH] '$path' does not exist."
            echo "$doc: note: [DOC_PATH] Fix -> update the path or delete the reference."
            dangling=$((dangling + 1))
        fi
    done < <(grep -oE "${PREFIX}[A-Za-z0-9_/+.-]+\.swift" "$doc" | sort -u)
done < <(git ls-files '*.md' | grep -vE '^docs/archive/|^docs/data-model-decisions\.md$|^docs/data-model-implementation-gap-report\.md$')

if [ "$dangling" -gt 0 ]; then
    echo "error: [DOC_PATH] $dangling dangling source path(s)."
    exit 1
fi

echo "note: [DOC_PATH] All documented source paths exist."
