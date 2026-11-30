#!/bin/bash
# Gets the merge gate records (refs/gates/<tier>/<tree>) that another Mac sent with run-merge-gate.sh --push. The Bash
# guard refuses a fetch that names refs/gates, so this is the one way in. It runs no gate row, and a merge gate row never
# runs it: under the gate no record counts.
#   scripts/verify/fetch-gate-stamps.sh
set -euo pipefail
[ "${MERGE_GATE:-}" != true ] || { echo "fetch-gate-stamps: a merge gate row fetches no gate record, because under the gate none counts, at scripts/verify/fetch-gate-stamps.sh:$LINENO. Fix: run it outside the gate, on the Mac that merges." >&2; exit 2; }
exec git fetch origin 'refs/gates/*:refs/gates/*'
