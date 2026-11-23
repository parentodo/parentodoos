#!/usr/bin/env bash
# Exports the full state graph of the M-GUIDE decided cfgs (create, resub, upgrade) for the graph replays
# (design-mguide-v2 7.1) to
#   parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph/<cfg>/
# as graph.json, states.txt.deflate and edges.txt.deflate (format: export-guide-graph.js, GuideGraph.tla).
#   .agents/skills/formal-guide-generation/export-guide-graph.sh [out-dir] [cfg ...]   (cfg: create resub upgrade)
#
# How: TLC model-checks GuideGraph-<cfg>.cfg, which is <cfg>.cfg plus the action property ExportEdge (the export
# refuses to run when anything else differs), so every invariant of the checked cfg holds on the exported graph.
# ExportEdge prints each generated transition as one tuple; export-guide-graph.js drops the ghosts and the duplicates
# they cause, requires one tuple per transition, one result per step from a state and an edge for every action the
# model enables in each source state, and writes both tables sorted, so the same model gives the same bytes. With all
# three cfgs it then requires an edge for every code path the design names (export-guide-graph.js --coverage).
# CALENDAR_ORACLE, when set to the oracle directory, first runs gen-guide-table.py --check, so the Table in the
# header is the oracle's. One TLC at a time; TLC_WORKERS 1..8 (default 4). The TLC log of upgrade is about 1 GB; it
# goes to a temp dir under TMPDIR and is removed at exit.
# Exit codes: 0 fixtures written, 1 TLC or the export checks failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph}"
shift || true
CFGS=("$@")
[[ ${#CFGS[@]} -gt 0 ]] || CFGS=(create resub upgrade)
SPEC="${SCRIPT_DIR}/GuideGraph.tla"
WORKERS="${TLC_WORKERS:-4}"
[[ "$WORKERS" =~ ^[0-9]+$ && "$WORKERS" -ge 1 && "$WORKERS" -le 8 ]] || { echo "ERROR: TLC_WORKERS must be 1..8" >&2; exit 2; }
# One pin for the folder: check.sh's.
PINNED_JAR_SHA256="$(sed -n 's/^PINNED_JAR_SHA256=\([0-9a-f]\{64\}\)$/\1/p' "${SCRIPT_DIR}/check.sh")"
TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
JAVA="${JAVA:-$(command -v java || true)}"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$PINNED_JAR_SHA256" ]] || { echo "ERROR: no PINNED_JAR_SHA256 in ${SCRIPT_DIR}/check.sh" >&2; exit 2; }
[[ -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found at $TLA2TOOLS (set TLA2TOOLS)" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working java (set JAVA)" >&2; exit 2; }
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
jar_sha="$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)"
if [[ "$jar_sha" != "$PINNED_JAR_SHA256" ]]; then
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19 (sha256 $PINNED_JAR_SHA256)" >&2
  exit 2
fi

if [[ -n "${CALENDAR_ORACLE:-}" ]]; then
  set +e
  python3 -I "${SCRIPT_DIR}/gen-guide-table.py" --oracle "$CALENDAR_ORACLE" --check
  gen=$?
  set -e
  [[ $gen -eq 2 ]] && { echo "ERROR: calendar oracle not found at $CALENDAR_ORACLE" >&2; exit 2; }
  [[ $gen -eq 0 ]] || { echo "ERROR: GuideTable.tla or AnchorShared.tla differs from the oracle" >&2; exit 1; }
fi

# A cfg without comments, blank lines and the PROPERTIES/ExportEdge lines: the graph cfg must equal the checked cfg.
body() { grep -v -e '^\\\*' -e '^ *$' -e '^PROPERTIES$' -e '^ *ExportEdge$' "$1"; }
for cfg in "${CFGS[@]}"; do
  case "$cfg" in create|resub|upgrade) ;; *) echo "ERROR: unknown cfg '$cfg' (create, resub, upgrade)" >&2; exit 1 ;; esac
  graph_cfg="${SCRIPT_DIR}/GuideGraph-${cfg}.cfg"
  if [[ "$(body "$graph_cfg")" != "$(body "${SCRIPT_DIR}/${cfg}.cfg")" ]]; then
    echo "ERROR: GuideGraph-${cfg}.cfg differs from ${cfg}.cfg beyond ExportEdge; the graph must use the checked cfg" >&2
    diff <(body "${SCRIPT_DIR}/${cfg}.cfg") <(body "$graph_cfg") >&2 || true
    exit 1
  fi
  grep -q '^ *ExportEdge$' "$graph_cfg" || { echo "ERROR: GuideGraph-${cfg}.cfg does not list ExportEdge" >&2; exit 1; }
  if grep -q '^VIEW' "$graph_cfg"; then echo "ERROR: GuideGraph-${cfg}.cfg has a VIEW; the export needs the full state" >&2; exit 1; fi
done

work="$(mktemp -d "${TMPDIR:-/tmp}/guide-graph.XXXXXX")"
trap 'rm -rf "$work"' EXIT
for cfg in "${CFGS[@]}"; do
  log="${work}/${cfg}.log"
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC -workers "$WORKERS" \
    -config "${SCRIPT_DIR}/GuideGraph-${cfg}.cfg" -metadir "${work}/meta-${cfg}" "$SPEC" > "$log" 2>&1
  code=$?
  set -e
  if [[ $code -ne 0 ]] || grep -q '^Error:' "$log" || ! grep -q 'No error has been found' "$log"; then
    echo "ERROR: TLC exited $code on GuideGraph-${cfg}.cfg; log follows" >&2
    grep -v -e '^<<' -e '^ *-\{0,1\}[0-9]' -e '^ *"' "$log" | tail -60 >&2
    exit 1
  fi
  echo "TLC ${cfg}: $(grep -E '^[0-9]+ states generated' "$log"), $(( $(date +%s) - start )) s"
  "$NODE" --max-old-space-size=8192 "${SCRIPT_DIR}/export-guide-graph.js" "$log" "${OUT}/${cfg}" "$cfg" "$jar_sha"
  rm -rf "$log" "${work}/meta-${cfg}"
done
if [[ ${#CFGS[@]} -eq 3 ]]; then
  "$NODE" "${SCRIPT_DIR}/export-guide-graph.js" --coverage "$OUT"
fi
