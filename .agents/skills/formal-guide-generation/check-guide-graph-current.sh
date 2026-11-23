#!/usr/bin/env bash
# Proves the committed M-GUIDE graph fixtures are what the model exports today. Runs export-guide-graph.sh into a temp
# dir and compares, per cfg, graph.json and both tables after decompression (the compressed bytes may differ between
# zlib builds):
#   parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph/{create,resub,upgrade}/
#   .agents/skills/formal-guide-generation/check-guide-graph-current.sh
# The export takes 7 to 11 minutes on the imac with TLC_WORKERS=8 (upgrade is most of it).
# Exit codes:
#   0 the committed fixtures are current
#   1 they differ (the first differing file is named), or the export failed
#   2 toolchain missing (Java, node, tla2tools.jar), or a tla2tools.jar other than the pinned 2.19
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed guide graph at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/guide-graph-current.XXXXXX")"
trap 'rm -rf "$fresh" "${fresh}.log"' EXIT
set +e
bash "${SCRIPT_DIR}/export-guide-graph.sh" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then
  cat "${fresh}.log" >&2
  exit 2
fi
if [[ $code -ne 0 ]]; then
  echo "GUIDE GRAPH: export-guide-graph.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
"$NODE" - "$COMMITTED" "$fresh" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");
const [committed, fresh] = process.argv.slice(2);
const list = (dir) => fs.readdirSync(dir, { recursive: true }).map(String).filter((name) => fs.statSync(path.join(dir, name)).isFile()).sort();
if (JSON.stringify(list(committed)) !== JSON.stringify(list(fresh))) {
  console.error("GUIDE GRAPH: the committed folder holds " + list(committed) + ", a fresh export " + list(fresh));
  process.exit(1);
}
const read = (dir, name) => {
  const bytes = fs.readFileSync(path.join(dir, name));
  return name.endsWith(".deflate") ? zlib.inflateRawSync(bytes) : bytes;
};
for (const name of list(fresh)) {
  if (!read(committed, name).equals(read(fresh, name))) {
    console.error("GUIDE GRAPH: " + name + " differs from a fresh export. Fix: run export-guide-graph.sh and commit the folder");
    process.exit(1);
  }
}
const summary = list(fresh).filter((name) => name.endsWith("graph.json")).map((name) => {
  const { cfg, counts } = JSON.parse(fs.readFileSync(path.join(fresh, name), "utf8"));
  return cfg + " " + counts.edges + " edges";
});
console.log("GUIDE GRAPH: current (" + summary.join(", ") + " match a fresh export)");
NODE
