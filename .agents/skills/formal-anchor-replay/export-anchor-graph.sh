#!/usr/bin/env bash
# Exports the full state graph of the anchor model's shift, recalc and shapes cfgs for the anchor graph replays to
#   parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/<cfg>/
# as graph.json, states.txt.deflate and edges.txt.deflate (format: export-anchor-graph.js, AnchorGraph.tla).
#   .agents/skills/formal-anchor-replay/export-anchor-graph.sh [out-dir] [cfg ...]   (cfg: shift recalc shapes)
#
# How: TLC model-checks AnchorGraph-<cfg>.cfg, which is <cfg>.cfg plus the action property ExportEdge (the export
# refuses to run when anything else differs), so every invariant and property of the checked cfg holds on the
# exported graph. ExportEdge prints each generated transition as one line; export-anchor-graph.js drops duplicates,
# requires one line per transition and an edge for every action the model enables in each source state, and
# writes both tables sorted, so the same model gives the same tables. One TLC at a time; TLC_WORKERS (default 4).
# The TLC log of recalc is about 2.5 GB; it goes to a temp dir under TMPDIR (point TMPDIR at a volume with room, on
# the M4 /Volumes/Build/Work) and is removed at exit.
# Exit codes: 0 fixtures written, 1 TLC or the export checks failed, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph}"
shift || true
CFGS=("$@")
[[ ${#CFGS[@]} -gt 0 ]] || CFGS=(shift recalc shapes)
SPEC="${SCRIPT_DIR}/AnchorGraph.tla"
LIBRARY="${ANCHOR_LIBRARY:-$(cd "${SCRIPT_DIR}/../formal-date-scheduler" 2>/dev/null && pwd || true)}"
WORKERS="${TLC_WORKERS:-4}"
PINNED_JAR_SHA256="$(sed -n 's/^PINNED_JAR_SHA256=\([0-9a-f]*\).*/\1/p' "${LIBRARY}/export-traces.sh" 2>/dev/null || true)"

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
[[ -n "$LIBRARY" && -f "${LIBRARY}/ShiftCore.tla" ]] || { echo "ERROR: ShiftCore.tla not found (set ANCHOR_LIBRARY)" >&2; exit 2; }
[[ -n "$PINNED_JAR_SHA256" ]] || { echo "ERROR: no PINNED_JAR_SHA256 in ${LIBRARY}/export-traces.sh" >&2; exit 2; }
jar_sha="$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)"
if [[ "$jar_sha" != "$PINNED_JAR_SHA256" ]]; then
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19 (sha256 $PINNED_JAR_SHA256)" >&2
  exit 2
fi

# A cfg from CONSTANTS on, without comments and the ExportEdge line: the graph cfg must equal the checked cfg.
body() { sed -n '/^CONSTANTS/,$p' "$1" | grep -v -e '^\\\*' -e '^ *ExportEdge$'; }
for cfg in "${CFGS[@]}"; do
  case "$cfg" in shift|recalc|shapes) ;; *) echo "ERROR: unknown cfg '$cfg' (shift, recalc, shapes)" >&2; exit 1 ;; esac
  graph_cfg="${SCRIPT_DIR}/AnchorGraph-${cfg}.cfg"
  if [[ "$(body "$graph_cfg")" != "$(body "${SCRIPT_DIR}/${cfg}.cfg")" ]]; then
    echo "ERROR: AnchorGraph-${cfg}.cfg differs from ${cfg}.cfg beyond ExportEdge; the graph must use the checked cfg" >&2
    diff <(body "${SCRIPT_DIR}/${cfg}.cfg") <(body "$graph_cfg") >&2 || true
    exit 1
  fi
  grep -q '^ *ExportEdge$' "$graph_cfg" || { echo "ERROR: AnchorGraph-${cfg}.cfg does not list ExportEdge" >&2; exit 1; }
done

work="$(mktemp -d "${TMPDIR:-/tmp}/anchor-graph.XXXXXX")"
trap 'rm -rf "$work"' EXIT
for cfg in "${CFGS[@]}"; do
  log="${work}/${cfg}.log"
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC "-DTLA-Library=${LIBRARY}" -cp "$TLA2TOOLS" tlc2.TLC -workers "$WORKERS" \
    -config "${SCRIPT_DIR}/AnchorGraph-${cfg}.cfg" -metadir "${work}/meta-${cfg}" "$SPEC" > "$log" 2>&1
  code=$?
  set -e
  if [[ $code -ne 0 ]] || grep -q '^Error:' "$log" || ! grep -q 'No error has been found' "$log"; then
    echo "ERROR: TLC exited $code on AnchorGraph-${cfg}.cfg; log follows" >&2
    grep -v '^"' "$log" | tail -60 >&2
    exit 1
  fi
  echo "TLC ${cfg}: $(grep -E '^[0-9]+ states generated' "$log"), $(( $(date +%s) - start )) s"
  "$NODE" --max-old-space-size=8192 "${SCRIPT_DIR}/export-anchor-graph.js" "$log" "${OUT}/${cfg}" "$cfg" "$jar_sha"
  rm -f "$log"
done
