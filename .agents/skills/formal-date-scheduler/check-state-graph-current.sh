#!/usr/bin/env bash
# Proves the committed state-graph fixtures are what the model exports today. Runs export-state-graph.sh into a temp
# dir and compares graph.json, which holds the counts and the sha256 of both uncompressed tables, and the tables
# themselves after decompression (the compressed bytes may differ between zlib builds):
#   parentodo-ios/ParentodoTests/Fixtures/FormalStateGraph/
#   .agents/skills/formal-date-scheduler/check-state-graph-current.sh
# Exit codes:
#   0 the committed fixtures are current
#   1 they differ (the first differing part is named), or the export failed
#   2 toolchain missing, or a tla2tools.jar other than the pinned 2.19
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalStateGraph"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed state graph at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/fds-graph-current.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$fresh" "${fresh}.log"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
set +e
bash "${SCRIPT_DIR}/export-state-graph.sh" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then
  cat "${fresh}.log" >&2
  exit 2
fi
if [[ $code -ne 0 ]]; then
  echo "STATE GRAPH: export-state-graph.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
"$NODE" - "$COMMITTED" "$fresh" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");
const [committed, fresh] = process.argv.slice(2);
const names = (dir) => fs.readdirSync(dir).sort();
if (JSON.stringify(names(committed)) !== JSON.stringify(names(fresh))) {
  console.error("STATE GRAPH: the committed folder holds " + names(committed) + ", a fresh export " + names(fresh));
  process.exit(1);
}
const read = (dir, name) => {
  const bytes = fs.readFileSync(path.join(dir, name));
  return name.endsWith(".deflate") ? zlib.inflateRawSync(bytes) : bytes;
};
for (const name of names(fresh)) {
  if (!read(committed, name).equals(read(fresh, name))) {
    console.error("STATE GRAPH: " + name + " differs from a fresh export. Fix: run export-state-graph.sh and commit the folder");
    process.exit(1);
  }
}
const { counts } = JSON.parse(fs.readFileSync(path.join(fresh, "graph.json"), "utf8"));
console.log("STATE GRAPH: current (" + counts.edges + " edges from " + counts.sources + " states match a fresh export)");
NODE
completed=true
