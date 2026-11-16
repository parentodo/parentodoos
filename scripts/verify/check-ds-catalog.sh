#!/usr/bin/env bash
# Every `struct DS...: View` declared at file scope in DesignSystem/Components must be drawn
# by a specimen in DSCatalog*.swift. The catalog feeds the previews and the render tests, so a
# component missing from it has no preview, no render test and no exported capture.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
COMPONENTS="$REPO_ROOT/parentodo-ios/Parentodo/Sources/DesignSystem/Components"

shopt -s nullglob
catalog=("$COMPONENTS"/DSCatalog*.swift)
if [ ${#catalog[@]} -eq 0 ]; then
    echo "error: [DS_CATALOG] no DSCatalog*.swift under $COMPONENTS."
    exit 1
fi

# Whole-file match: a generic declaration may wrap before its conformance list.
types="$(perl -0777 -ne '
    while (/^(?:public |internal )?struct (DS\w+)\s*(?:<[^{]*?>)?\s*:([^{]*)\{/mg) {
        my ($name, $conformances) = ($1, $2);
        print "$name\n" if $conformances =~ /\bView\b/;
    }' "$COMPONENTS"/*.swift | sort -u)"

failures=0
for type in $types; do
    if ! grep -qw "$type" "${catalog[@]}"; then
        echo "error: [DS_CATALOG] $type has no specimen."
        echo "note: [DS_CATALOG] Fix -> add a DSCatalog.Component case and draw $type in specimens(for:)."
        failures=$((failures + 1))
    fi
done

if [ "$failures" -gt 0 ]; then
    echo "error: [DS_CATALOG] $failures problem(s)."
    exit 1
fi

echo "note: [DS_CATALOG] $(wc -w <<<"$types" | tr -d ' ') DS views checked."
