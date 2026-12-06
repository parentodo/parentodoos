#!/usr/bin/env bash
# Exports the state graphs of today's code (GraphRace, GraphSession, GraphPermission, GraphRefresh) as the
# walk-cover fixtures of FormalReconcilerGraphReplayTests, to the folder
#   parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerGraph/
#   .agents/skills/formal-scheduler/export-graph.sh [out-dir]
#
# How: TLC model-checks each Graph cfg with VIEW GraphView (the state without ghosts) and -dump dot,actionlabels,
# one worker; every listed invariant is checked on each state. export-graph.js turns each dot into driver edges
# (an external step and its internal closure), checks that no edge parks two gates the driver cannot tell apart,
# builds a walk cover from the initial states and writes the tables (format in export-graph.js). The same pinned
# jar writes the same bytes.
# Exit codes: 0 fixtures written, 1 TLC or the export checks failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerGraph}"
GRAPHS=(GraphRace GraphSession GraphPermission GraphRefresh)
# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
find_jar
find_java
NODE="${NODE:-$(command -v node || true)}"
[[ -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found (set TLA2TOOLS)" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working java (set JAVA)" >&2; exit 2; }
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
if [[ "$(jar_sha256)" != "$PINNED_JAR_SHA256" ]]; then
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19 (sha256 $PINNED_JAR_SHA256); another jar may build another graph" >&2
  exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/fsched-graph.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
mkdir -p "${work}/tmp"
cp "${SCRIPT_DIR}/RescheduleCoordinator.tla" "${work}/"
rm -rf "$OUT"
mkdir -p "$OUT"
for graph in "${GRAPHS[@]}"; do
  { cat "${SCRIPT_DIR}/${graph}.cfg"; echo "VIEW GraphView"; } > "${work}/${graph}.cfg"
  set +e
  (cd "$work" && "$JAVA" -XX:+UseParallelGC -Djava.io.tmpdir="${work}/tmp" -cp "$TLA2TOOLS" tlc2.TLC \
    -dump dot,actionlabels "${graph}.dot" -workers 1 -deadlock \
    -config "${graph}.cfg" -metadir "meta-${graph}" RescheduleCoordinator.tla > "${graph}.log" 2>&1)
  code=$?
  set -e
  if [[ $code -ne 0 ]] || ! grep -q "No error has been found" "${work}/${graph}.log"; then
    echo "ERROR: TLC on ${graph} exited $code; log follows" >&2
    tail -60 "${work}/${graph}.log" >&2
    exit 1
  fi
  "$NODE" --max-old-space-size=12000 "${SCRIPT_DIR}/export-graph.js" "$graph" "${work}/${graph}.dot" "$OUT"
  rm -f "${work}/${graph}.dot"
done
completed=true
