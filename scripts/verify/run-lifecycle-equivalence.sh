#!/bin/bash
# Runs the client/server payload equivalence check on offset ports. The Swift payload fixture is
# produced by TodoLifecycleClientMutationTests in the ParentodoTests unit pass, on the same machine
# and before this script:
#   scripts/build/xcodebuild-test.sh ... -only-testing:ParentodoTests/TodoLifecycleClientMutationTests
# The hook-level gate is static (scripts/verify/checks.d/52-require-exports.sh); this full run
# needs a simulator and an emulator, so no git hook runs it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OFFSET=420
PROJECT="${PARENTODO_RULES_PROJECT:-parentodo-4e4c6}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port-offset) OFFSET="${2:?--port-offset needs a number}"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

BASE_CONFIG="$REPO_DIR/firebase.rules-test.json"
[[ -f "$BASE_CONFIG" ]] || { echo "missing $BASE_CONFIG" >&2; exit 2; }

WORK_DIR="$(mktemp -d /tmp/parentodo-equivalence.XXXXXX)"
CONFIG="$WORK_DIR/firebase.rules-test.json"
completed=false; trap 'exit_status=$?; rm -rf "$WORK_DIR"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

node - "$BASE_CONFIG" "$CONFIG" "$WORK_DIR/ports.env" "$OFFSET" "$REPO_DIR" <<'NODE'
const fs = require("fs");
const path = require("path");
const [base, out, portsFile, offsetRaw, repoDir] = process.argv.slice(2);
const offset = Number(offsetRaw);
if (!Number.isInteger(offset) || offset < 0) {
  console.error("port offset must be a non-negative integer");
  process.exit(2);
}
const config = JSON.parse(fs.readFileSync(base, "utf8"));
const ports = {};
config.emulators = config.emulators || {};
config.emulators.hub = config.emulators.hub || { port: 4400 };
config.emulators.logging = config.emulators.logging || { port: 4500 };
for (const [name, value] of Object.entries(config.emulators)) {
  if (value && typeof value === "object" && typeof value.port === "number") {
    value.port += offset;
    ports[name] = value.port;
  }
}
for (const key of ["rules", "indexes"]) {
  const target = config.firestore && config.firestore[key];
  if (typeof target === "string" && !path.isAbsolute(target)) {
    config.firestore[key] = path.join(repoDir, target);
  }
}
fs.writeFileSync(out, JSON.stringify(config, null, 2));
fs.writeFileSync(portsFile, `FIRESTORE_PORT=${ports.firestore}\n`);
NODE

# shellcheck disable=SC1090
. "$WORK_DIR/ports.env"

cd "$REPO_DIR"
completed=true; exec env \
  FIRESTORE_EMULATOR_HOST="127.0.0.1:$FIRESTORE_PORT" \
  firebase emulators:exec \
  --config "$CONFIG" \
  --only firestore \
  --project "$PROJECT" \
  "node scripts/verify/verify-lifecycle-client-payloads.js"
