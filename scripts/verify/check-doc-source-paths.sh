#!/usr/bin/env bash
# Historical records are exempt by docs/AGENTS.md: they describe past state.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PREFIX="parentodo-ios/Parentodo/Sources/"
cd "$REPO_ROOT"

# No EXIT trap removes the scratch folder: /bin/bash 3.2 ends a fatal shell error after such a trap with status 0.
scratch="$(mktemp -d "${TMPDIR:-/tmp}/doc-source-paths.XXXXXX")"
docs="$scratch/docs"
paths="$scratch/paths"

stop() {
    rm -rf "$scratch"
    echo "error: [DOC_SCAN] $1, so the documents were not all judged."
    exit 1
}

git ls-files -z '*.md' > "$docs" || stop "git could not list the Markdown files"

dangling=0
while IFS= read -r -d '' doc; do
    case "$doc" in
        docs/archive/*|docs/data-model-decisions.md|docs/data-model-implementation-gap-report.md) continue ;;
    esac
    [ -f "$doc" ] || continue
    found=0
    grep -oE "${PREFIX}[A-Za-z0-9_/+.-]+\.swift" "$doc" > "$paths" || found=$?
    # grep ends 1 for a document that names no source path.
    [ "$found" -le 1 ] || stop "grep could not read $doc"
    sort -u -o "$paths" "$paths" || stop "sort could not order the paths of $doc"
    while IFS= read -r path; do
        if [ ! -f "$path" ]; then
            echo "$doc: error: [DOC_PATH] '$path' does not exist."
            echo "$doc: note: [DOC_PATH] Fix -> update the path or delete the reference."
            dangling=$((dangling + 1))
        fi
    done < "$paths"
done < "$docs"
rm -rf "$scratch"

if [ "$dangling" -gt 0 ]; then
    echo "error: [DOC_PATH] $dangling dangling source path(s)."
    exit 1
fi

echo "note: [DOC_PATH] All documented source paths exist."
