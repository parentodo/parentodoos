#!/usr/bin/env bash
# Proves the committed anchor graph fixtures are what the model exports today. Runs export-anchor-graph.sh into a
# temp dir and compares, per cfg, graph.json (counts and the sha256 of both uncompressed tables) and the tables
# themselves after decompression (the compressed bytes may differ between zlib builds):
#   parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/{shift,recalc,shapes}/
#   .agents/skills/formal-anchor-replay/check-anchor-graph-current.sh
# Exit codes:
#   0 the committed fixtures are current
#   1 they differ (the first differing file is named), or the export failed
#   2 toolchain missing (Java, node, tla2tools.jar), or a tla2tools.jar other than the pinned 2.19
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed anchor graph at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/anchor-graph-current.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$fresh" "${fresh}.log"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
set +e
bash "${SCRIPT_DIR}/export-anchor-graph.sh" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then
  cat "${fresh}.log" >&2
  exit 2
fi
if [[ $code -ne 0 ]]; then
  echo "ANCHOR GRAPH: export-anchor-graph.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
"$NODE" - "$COMMITTED" "$fresh" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");
const [committed, fresh] = process.argv.slice(2);
// The graph folders only: swift-known-differences.txt beside them holds the Swift pins, not export output.
const list = (dir) => fs.readdirSync(dir, { recursive: true }).map(String)
  .filter((name) => /^(shift|recalc|shapes)\//.test(name) && fs.statSync(path.join(dir, name)).isFile()).sort();
if (JSON.stringify(list(committed)) !== JSON.stringify(list(fresh))) {
  console.error("ANCHOR GRAPH: the committed folder holds " + list(committed) + ", a fresh export " + list(fresh));
  process.exit(1);
}
const read = (dir, name) => {
  const bytes = fs.readFileSync(path.join(dir, name));
  return name.endsWith(".deflate") ? zlib.inflateRawSync(bytes) : bytes;
};
for (const name of list(fresh)) {
  if (!read(committed, name).equals(read(fresh, name))) {
    console.error("ANCHOR GRAPH: " + name + " differs from a fresh export. Fix: run export-anchor-graph.sh and commit the folder");
    process.exit(1);
  }
}
const summary = list(fresh).filter((name) => name.endsWith("graph.json")).map((name) => {
  const { cfg, counts } = JSON.parse(fs.readFileSync(path.join(fresh, name), "utf8"));
  return cfg + " " + counts.edges + " edges";
});
console.log("ANCHOR GRAPH: current (" + summary.join(", ") + " match a fresh export)");
NODE
completed=true
