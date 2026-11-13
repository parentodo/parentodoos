#!/bin/bash
# Runs the Firestore rules suite on offset ports, because the app's integration lane holds
# 8080/9099 with a permissive emulator (firebase.json's Firestore config is a named-database
# array the emulator cannot apply), so a client write that violates firestore.rules passes there.
#
# Usage: ./scripts/verify/run-rules-suite.sh [--port-offset N]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OFFSET=300
PROJECT="${PARENTODO_RULES_PROJECT:-parentodo-4e4c6}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port-offset) OFFSET="${2:?--port-offset needs a number}"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

BASE_CONFIG="$REPO_DIR/firebase.rules-test.json"
[[ -f "$BASE_CONFIG" ]] || { echo "missing $BASE_CONFIG" >&2; exit 2; }

WORK_DIR="$(mktemp -d /tmp/parentodo-rules-suite.XXXXXX)"
CONFIG="$WORK_DIR/firebase.rules-test.json"
trap 'rm -rf "$WORK_DIR"' EXIT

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
// Relative rules/index paths resolve against the config file, which lives in /tmp here.
for (const key of ["rules", "indexes"]) {
  const target = config.firestore && config.firestore[key];
  if (typeof target === "string" && !path.isAbsolute(target)) {
    config.firestore[key] = path.join(repoDir, target);
  }
}
fs.writeFileSync(out, JSON.stringify(config, null, 2));
fs.writeFileSync(
  portsFile,
  `FIRESTORE_PORT=${ports.firestore}\nAUTH_PORT=${ports.auth}\n`,
);
NODE

# shellcheck disable=SC1090
. "$WORK_DIR/ports.env"

cd "$REPO_DIR"
exec env \
  FIRESTORE_EMULATOR_HOST="127.0.0.1:$FIRESTORE_PORT" \
  FIREBASE_AUTH_EMULATOR_HOST="127.0.0.1:$AUTH_PORT" \
  firebase emulators:exec \
  --config "$CONFIG" \
  --only auth,firestore \
  --project "$PROJECT" \
  "node scripts/verify/test-firestore-rules.js"
