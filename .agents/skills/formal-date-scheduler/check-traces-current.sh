#!/usr/bin/env bash
# Proves the committed TLC traces are what the model exports today. Regenerates them with export-traces.sh into a
# temp dir and compares that folder with the committed one, file names and bytes:
#   parentodo-ios/ParentodoTests/Fixtures/FormalTraces/tlc/
#   .agents/skills/formal-date-scheduler/check-traces-current.sh
# Exit codes:
#   0 the committed traces are current
#   1 they differ (the diff follows), or the export failed (TLC or the trace checks)
#   2 toolchain missing: no java, no node, no tla2tools.jar, or a tla2tools.jar other than the pinned 2.19,
#     because another jar may pick other behaviours and a diff would prove nothing
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalTraces/tlc"
EXPORT="${SCRIPT_DIR}/export-traces.sh"

# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
find_jar
[[ -n "${TLA2TOOLS:-}" && -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found (set TLA2TOOLS)" >&2; exit 2; }
if [[ "$(jar_sha256)" != "$PINNED_JAR_SHA256" ]]; then
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19 (sha256 $PINNED_JAR_SHA256); traces from another jar cannot be compared" >&2
  exit 2
fi
export TLA2TOOLS
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed traces at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/fds-traces-current.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$fresh" "${fresh}.log" "${fresh}.diff"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
set +e
bash "$EXPORT" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then
  cat "${fresh}.log" >&2
  exit 2
fi
if [[ $code -ne 0 ]]; then
  echo "TRACES: export-traces.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
if diff -r "$COMMITTED" "$fresh" > "${fresh}.diff" 2>&1; then
  echo "TRACES: current ($(find "$COMMITTED" -name 'tlc-*.json' | wc -l | tr -d ' ') files match a fresh export)"
  completed=true; exit 0
fi
echo "TRACES: the committed traces differ from a fresh export. Fix: run export-traces.sh and commit the folder" >&2
sed -n '1,40p' "${fresh}.diff" | cut -c1-300 >&2
exit 1
