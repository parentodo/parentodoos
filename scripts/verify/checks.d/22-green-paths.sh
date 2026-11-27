#!/usr/bin/env bash
# run-checks: tree
# GREEN-PATH, SWALLOWED-RESULT: a gate script may not end green before its verdict or throw a result away, and each
# "# green-ok: <reason>" marker is counted in scripts/verify/green-ok-counts.json (check-green-paths.js).
# tree, not outside: both modes read only files of the tree under check (the scoped shell files and the count file)
# and compare them with each other. No ref, no HEAD and no landing base is read: a count may rise, so an older count
# file has nothing to refuse that equality inside one tree does not refuse. --staged only asks which paths are
# staged, which is the staged tree over HEAD's tree, the input a tree pass is keyed on.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"
exec node scripts/verify/check-green-paths.js "$@"
