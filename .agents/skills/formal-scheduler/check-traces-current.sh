#!/usr/bin/env bash
# Proves the committed reconciler traces are what the model exports today. Runs export-traces.sh into a temp dir
# and compares that folder with the committed one, file names and bytes:
#   parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces/
#   .agents/skills/formal-scheduler/check-traces-current.sh
# Exit codes: 0 current, 1 they differ (the diff follows) or the export failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces"
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed traces at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/fsched-traces-current.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$fresh" "${fresh}.log"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
set +e
bash "${SCRIPT_DIR}/export-traces.sh" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then cat "${fresh}.log" >&2; exit 2; fi
if [[ $code -ne 0 ]]; then
  echo "TRACES: export-traces.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
if ! diff -r "$COMMITTED" "$fresh" > "${fresh}.diff" 2>&1; then
  echo "TRACES: the committed traces differ from a fresh export" >&2
  head -40 "${fresh}.diff" >&2
  rm -f "${fresh}.diff"
  exit 1
fi
rm -f "${fresh}.diff"
echo "TRACES: current ($(ls "$COMMITTED" | wc -l | tr -d ' ') files match a fresh export)"
completed=true
