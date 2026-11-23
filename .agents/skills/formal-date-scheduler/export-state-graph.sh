#!/usr/bin/env bash
# Exports the core pass's full state graph for the state-graph replays to the folder
#   parentodo-ios/ParentodoTests/Fixtures/FormalStateGraph/
# as graph.json, states.txt.deflate and edges.txt.deflate (format: export-state-graph.js). The Node replay
# (functions/test/formal-state-graph-replay.test.js) and the Swift replay (FormalStateGraphReplayTests) run every edge.
#   .agents/skills/formal-date-scheduler/export-state-graph.sh [out-dir]
#
# How: TLC model-checks StateGraph.cfg (the core pass constants of FuzzyDateScheduler.cfg; the export refuses to run
# when they differ) with a VIEW that keeps one state per edge, and every core invariant is checked on each. ExportEdge
# prints each edge as one line; export-state-graph.js drops duplicates, checks that every state holds an edge for every
# action the model enables there, and writes both tables sorted, so the same model gives the same tables.
# TLC_WORKERS caps the TLC workers (default auto); the tables do not depend on it (duplicates dropped, then sorted).
# Exit codes: 0 fixtures written, 1 TLC or the export checks failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalStateGraph}"
SPEC="${SCRIPT_DIR}/StateGraph.tla"
CFG="${SCRIPT_DIR}/StateGraph.cfg"
CORE_CFG="${SCRIPT_DIR}/FuzzyDateScheduler.cfg"
PINNED_JAR_SHA256="$(sed -n 's/^PINNED_JAR_SHA256=\([0-9a-f]*\).*/\1/p' "${SCRIPT_DIR}/export-traces.sh")"

if [[ -z "${TLA2TOOLS:-}" ]]; then
  for candidate in "${HOME}/.local/share/tla/tla2tools.jar" "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar"; do
    if [[ -f "$candidate" ]]; then TLA2TOOLS="$candidate"; break; fi
  done
fi
if [[ -z "${JAVA:-}" ]]; then
  for candidate in "$(command -v java || true)" /opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java; do
    if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" -version >/dev/null 2>&1; then JAVA="$candidate"; break; fi
  done
fi
JAVA="${JAVA:-}"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "${TLA2TOOLS:-}" && -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found (set TLA2TOOLS)" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working java (set JAVA)" >&2; exit 2; }
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
[[ -n "$PINNED_JAR_SHA256" ]] || { echo "ERROR: no PINNED_JAR_SHA256 in export-traces.sh" >&2; exit 2; }
jar_sha="$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)"
if [[ "$jar_sha" != "$PINNED_JAR_SHA256" ]]; then
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19 (sha256 $PINNED_JAR_SHA256)" >&2
  exit 2
fi

constants() { sed -n '/^CONSTANTS/,/^INVARIANTS/p' "$1"; }
if [[ "$(constants "$CFG")" != "$(constants "$CORE_CFG")" ]]; then
  echo "ERROR: the CONSTANTS of StateGraph.cfg differ from FuzzyDateScheduler.cfg; the graph must use the core pass bounds" >&2
  diff <(constants "$CORE_CFG") <(constants "$CFG") >&2 || true
  exit 1
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/fds-graph.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "${work}/tmp"
set +e
"$JAVA" -XX:+UseParallelGC -Djava.io.tmpdir="${work}/tmp" -cp "$TLA2TOOLS" tlc2.TLC -workers "${TLC_WORKERS:-auto}" \
  -config "$CFG" -metadir "${work}/meta" "$SPEC" > "${work}/tlc.log" 2>&1
code=$?
set -e
if [[ $code -ne 0 ]] || grep -q '^Error:' "${work}/tlc.log" || ! grep -q 'No error has been found' "${work}/tlc.log"; then
  echo "ERROR: TLC exited $code; log follows" >&2
  grep -v '^"' "${work}/tlc.log" | tail -60 >&2
  exit 1
fi
grep -E '^[0-9]+ states generated' "${work}/tlc.log"
"$NODE" "${SCRIPT_DIR}/export-state-graph.js" "${work}/tlc.log" "$OUT" "$jar_sha"
