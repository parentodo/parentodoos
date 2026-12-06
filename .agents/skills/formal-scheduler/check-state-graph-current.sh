#!/usr/bin/env bash
# Proves the committed reconciler graph walks are what the model exports today. Runs export-graph.sh into a temp dir
# and compares every file with the committed one: the <graph>.json counts and table hashes, and each table after
# decompression (the compressed bytes may differ between zlib builds):
#   parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerGraph/
#   .agents/skills/formal-scheduler/check-state-graph-current.sh
# Exit codes: 0 current, 1 they differ (the first differing file is named) or the export failed, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
COMMITTED="${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerGraph"
NODE="${NODE:-$(command -v node || true)}"
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
[[ -d "$COMMITTED" ]] || { echo "ERROR: no committed graph walks at $COMMITTED" >&2; exit 1; }

fresh="$(mktemp -d "${TMPDIR:-/tmp}/fsched-graph-current.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$fresh" "${fresh}.log"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
set +e
bash "${SCRIPT_DIR}/export-graph.sh" "$fresh" > "${fresh}.log" 2>&1
code=$?
set -e
if [[ $code -eq 2 ]]; then cat "${fresh}.log" >&2; exit 2; fi
if [[ $code -ne 0 ]]; then
  echo "STATE GRAPH: export-graph.sh failed (exit $code); log follows" >&2
  cat "${fresh}.log" >&2
  exit 1
fi
"$NODE" - "$COMMITTED" "$fresh" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");
const [committed, fresh] = process.argv.slice(2);
const names = (dir) => fs.readdirSync(dir).sort();
const read = (dir, name) => {
  const bytes = fs.readFileSync(path.join(dir, name));
  return name.endsWith(".deflate") ? zlib.inflateRawSync(bytes) : bytes;
};
const a = names(committed);
const b = names(fresh);
if (a.join() !== b.join()) {
  console.error("STATE GRAPH: the committed files [" + a.join(", ") + "] differ from a fresh export's [" + b.join(", ") + "]");
  process.exit(1);
}
for (const name of a) {
  if (!read(committed, name).equals(read(fresh, name))) {
    console.error("STATE GRAPH: " + name + " differs from a fresh export");
    process.exit(1);
  }
}
console.log("STATE GRAPH: current (" + a.length + " files match a fresh export)");
NODE
completed=true
