#!/usr/bin/env bash
# Proves the committed sync-graph fixtures are what the model exports today. Runs export-sync-graph.sh into a temp
# dir and compares, per scenario, graph.json (counts and the sha256 of each uncompressed table) and the tables
# themselves after decompression (the compressed bytes may differ between zlib builds):
#   parentodo-ios/ParentodoTests/Fixtures/FormalSyncGraph/<scenario>/
#   .agents/skills/formal-sync-scheduler/check-sync-graph-current.sh
# Exit codes:
#   0 the committed fixtures are current
#   1 they differ (the first differing file is named), or the export failed
#   2 toolchain missing, or a tla2tools.jar other than the pinned one
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalSyncGraph"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed sync graph at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/sync-graph-current.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$fresh" "${fresh}.log"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
set +e
bash "${SCRIPT_DIR}/export-sync-graph.sh" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then
  cat "${fresh}.log" >&2
  exit 2
fi
if [[ $code -ne 0 ]]; then
  echo "SYNC GRAPH: export-sync-graph.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
"$NODE" - "$COMMITTED" "$fresh" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");
const [committed, fresh] = process.argv.slice(2);
const names = (dir) => fs.readdirSync(dir).sort();
// The root also holds the Swift replay's own fixtures (shift-requests.json, rule-census.json), which the export does
// not write; only the scenario folders are compared.
const scenarios = (dir) => names(dir).filter((name) => fs.statSync(path.join(dir, name)).isDirectory());
const read = (dir, name) => {
  const bytes = fs.readFileSync(path.join(dir, name));
  return name.endsWith(".deflate") ? zlib.inflateRawSync(bytes) : bytes;
};
if (JSON.stringify(scenarios(committed)) !== JSON.stringify(scenarios(fresh))) {
  console.error("SYNC GRAPH: the committed folder holds scenarios " + scenarios(committed) + ", a fresh export " + scenarios(fresh)
    + ". Fix: run export-sync-graph.sh and commit the folder");
  process.exit(1);
}
const summary = [];
for (const scenario of scenarios(fresh)) {
  const [a, b] = [path.join(committed, scenario), path.join(fresh, scenario)];
  if (JSON.stringify(names(a)) !== JSON.stringify(names(b))) {
    console.error("SYNC GRAPH: " + scenario + " holds " + names(a) + ", a fresh export " + names(b));
    process.exit(1);
  }
  for (const name of names(b)) {
    if (!read(a, name).equals(read(b, name))) {
      console.error("SYNC GRAPH: " + scenario + "/" + name + " differs from a fresh export. Fix: run export-sync-graph.sh and commit the folder");
      process.exit(1);
    }
  }
  const { counts } = JSON.parse(fs.readFileSync(path.join(b, "graph.json"), "utf8"));
  summary.push(scenario + " " + counts.edges + " edges, " + counts.states + " states");
}
console.log("SYNC GRAPH: current (" + summary.join("; ") + ")");
NODE
completed=true
