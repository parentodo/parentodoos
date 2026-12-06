#!/usr/bin/env bash
# Exports the state graph of each landed SyncScheduler scenario for the sync-graph replays (design plan steps 6-10):
#   parentodo-ios/ParentodoTests/Fixtures/FormalSyncGraph/<scenario>/
# graph.json, states.txt.deflate, edges.txt.deflate and witness.txt.deflate (format: export-sync-graph.js).
#   .agents/skills/formal-sync-scheduler/export-sync-graph.sh [out-dir] [scenario...]
# With no scenario, every landed/<scenario>.cfg is exported, each into <out-dir>/<scenario>.
#
# landed/<scenario>.cfg holds the scenario's CONSTANTS with FIX = the fixes in the code at this commit. Every other
# constant must equal <scenario>-codetoday.cfg, the cfg check.sh model-checks; the export refuses to run otherwise.
# TLC runs SyncGraph.tla (SyncScheduler unchanged, each step printed) with one worker, because each edge line
# belongs to the source line printed before it. No invariant is checked here (check.sh does that), so TLC explores
# the whole graph even where the code today breaks one. export-sync-graph.js then checks every state's edges against
# the actions the model enables there and writes the tables sorted, so the same model gives the same bytes.
# TLC_XMX sets the TLC heap (default 6g), NODE_XMX_MB the converter heap (default 8192).
# Exit codes: 0 fixtures written, 1 TLC or the export checks failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=lib.sh
# lib.sh sources scripts/verify/lib/tla-toolchain.sh, which sets PINNED_JAR_SHA256.
source "${SCRIPT_DIR}/lib.sh"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalSyncGraph}"
shift || true
declare -a scenarios=("$@")
if [[ $# -eq 0 ]]; then
  for cfg in "${SCRIPT_DIR}"/landed/*.cfg; do scenarios+=("$(basename "$cfg" .cfg)"); done
fi

find_toolchain
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }

# The constant lines of a cfg's CONSTANTS block, FIX left out.
constants_but_fix() {
  awk '/^CONSTANTS/ { on = 1; next } /^[^[:space:]]/ { on = 0 } on && NF' "$1" | grep -v '^[[:space:]]*FIX = ' || true
}

work="$(mktemp -d "${TMPDIR:-/tmp}/sync-graph.XXXXXX")"
work="$(cd "$work" && pwd -P)"
completed=false; trap 'exit_status=$?; rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
cp "${SCRIPT_DIR}/SyncScheduler.tla" "${SCRIPT_DIR}/SyncGraph.tla" "$work/"
for scenario in "${scenarios[@]}"; do
  landed="${SCRIPT_DIR}/landed/${scenario}.cfg"
  today="${SCRIPT_DIR}/${scenario}-codetoday.cfg"
  [[ -f "$landed" ]] || { echo "ERROR: no landed cfg $landed" >&2; exit 1; }
  [[ -f "$today" ]] || { echo "ERROR: no codetoday cfg $today for scenario $scenario" >&2; exit 1; }
  if [[ -z "$(constants_but_fix "$landed")" || "$(constants_but_fix "$landed")" != "$(constants_but_fix "$today")" ]]; then
    echo "ERROR: the CONSTANTS of landed/${scenario}.cfg (FIX aside) differ from ${scenario}-codetoday.cfg; the graph must use the checked bounds" >&2
    diff <(constants_but_fix "$today") <(constants_but_fix "$landed") >&2 || true
    exit 1
  fi
  cp "$landed" "${work}/${scenario}.cfg"
  log="${work}/${scenario}.log"
  start=$(date +%s)
  set +e
  (cd "$work" && "$JAVA" -Xmx"${TLC_XMX:-6g}" -XX:+UseParallelGC -Djava.io.tmpdir="$work" -cp "$TLA2TOOLS" tlc2.TLC \
    -workers 1 -config "${scenario}.cfg" -metadir "meta-${scenario}" SyncGraph.tla > "$log" 2>&1)
  code=$?
  set -e
  if [[ $code -ne 0 ]] || grep -q '^Error:' "$log" || ! grep -q '^Model checking completed. No error has been found.' "$log"; then
    echo "ERROR: TLC exited $code on ${scenario}; log follows" >&2
    grep -v '^"' "$log" | tail -60 >&2
    exit 1
  fi
  echo "${scenario}: $(grep -E '^[0-9]+ states generated' "$log"), TLC $(( $(date +%s) - start )) s"
  "$NODE" --max-old-space-size="${NODE_XMX_MB:-8192}" "${SCRIPT_DIR}/export-sync-graph.js" "$log" "${OUT}/${scenario}" "$PINNED_JAR_SHA256" "landed/${scenario}.cfg"
  rm -f "$log"
done
completed=true
