#!/usr/bin/env bash
# Exports TLC behaviours of RescheduleCoordinator.tla as replay fixtures, one JSON per trace, to the folder
#   parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces/
# FormalReconcilerTraceReplayTests drives each through the real RescheduleCoordinator with the formal driver.
#   .agents/skills/formal-scheduler/export-traces.sh [out-dir]
#
# How: TLC -simulate over TraceExport.cfg with a fixed seed, one worker and a fixed behaviour count writes every
# behaviour with file=; every listed invariant is checked on every state. export-traces.js classifies each step,
# drops the traces the driver cannot check deterministically (and counts them), and writes the rest with sorted keys
# and sha-based names, so the same jar writes the same bytes on every run.
# Exit codes: 0 fixtures written, 1 TLC or the conversion failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces}"
SPEC="${SCRIPT_DIR}/RescheduleCoordinator.tla"
CFG="${SCRIPT_DIR}/TraceExport.cfg"
SEED=20310106
BEHAVIOURS=300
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
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19 (sha256 $PINNED_JAR_SHA256); another jar may pick other behaviours" >&2
  exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/fsched-export.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
mkdir -p "${work}/tmp" "${work}/traces"
set +e
"$JAVA" -XX:+UseParallelGC -Djava.io.tmpdir="${work}/tmp" -cp "$TLA2TOOLS" tlc2.TLC \
  -simulate "file=${work}/traces/t,num=${BEHAVIOURS}" -depth 40 -seed "$SEED" -workers 1 -deadlock \
  -config "$CFG" -metadir "${work}/meta" "$SPEC" > "${work}/tlc.log" 2>&1
code=$?
set -e
if [[ $code -ne 0 ]] || grep -q '^Error:' "${work}/tlc.log"; then
  echo "ERROR: TLC exited $code; log follows" >&2
  tail -60 "${work}/tlc.log" >&2
  exit 1
fi
"$NODE" "${SCRIPT_DIR}/export-traces.js" "${work}/traces" "$OUT"
completed=true
