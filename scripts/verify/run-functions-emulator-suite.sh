#!/bin/bash
# Runs the functions emulator suites (npm run test:emulator) against Auth, Firestore and
# Functions emulators that enforce firestore.rules. firebase.json lists three Firestore
# databases, and firebase-tools loads no rules for a multi-database config, so the suites
# start their own emulators from the single-database firebase.rules-test.json instead.
# Runs at one port offset on one Mac take turns on lib/emulator-lease.sh.
#
# Usage: ./scripts/verify/run-functions-emulator-suite.sh [--port-offset N] [--node-test-flag=...] [test files under functions/...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OFFSET=0
PROJECT="${PARENTODO_RULES_PROJECT:-parentodo-4e4c6}"
TESTS=()
NODE_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port-offset) OFFSET="${2:?--port-offset needs a number}"; shift 2 ;;
    --*) NODE_FLAGS+=("$1"); shift ;;
    *) TESTS+=("$1"); shift ;;
  esac
done
# The default run is two node --test runs, one after the other. The account deletion files write Members and
# purge families, and the triggers those writes fire run on in the Functions emulator after their test ends;
# in the same run they delayed the trigger waits of the first group (birth-date-correction, member cascade).
LATER_TESTS=()
if [[ ${#TESTS[@]} -eq 0 ]]; then
  TESTS=(test/dmv2-emulator.integration.test.js test/birth-date-correction.integration.test.js test/departed-operations.integration.test.js)
  LATER_TESTS=(test/family-purge.integration.test.js test/account-deletion.integration.test.js test/formal-account-deletion-replay.integration.test.js)
fi

BASE_CONFIG="$REPO_DIR/firebase.rules-test.json"
[[ -f "$BASE_CONFIG" ]] || { echo "missing $BASE_CONFIG" >&2; exit 2; }

# The config stays in the repo root (gitignored pattern) so its relative functions source
# and rules paths resolve the same way they do for firebase.json.
CONFIG="$REPO_DIR/.firebase-emulators.functions-suite.$$.json"
PORTS_FILE="$(mktemp /tmp/parentodo-functions-suite.XXXXXX)"
# warm-emulator-triggers.js reads the emulator's "Finished" lines from this copy of firebase's output.
EMULATOR_LOG="$(mktemp /tmp/parentodo-functions-suite-log.XXXXXX)"
completed=false; trap 'exit_status=$?; rm -f "$CONFIG" "$PORTS_FILE" "$EMULATOR_LOG"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

node - "$BASE_CONFIG" "$CONFIG" "$PORTS_FILE" "$OFFSET" <<'NODE'
const fs = require("fs");
const [base, out, portsFile, offsetRaw] = process.argv.slice(2);
const offset = Number(offsetRaw);
if (!Number.isInteger(offset) || offset < 0) {
  console.error("port offset must be a non-negative integer");
  process.exit(2);
}
const config = JSON.parse(fs.readFileSync(base, "utf8"));
if (Array.isArray(config.firestore)) {
  console.error("firebase.rules-test.json must keep a single Firestore database, or the emulator loads no rules");
  process.exit(2);
}
config.emulators = config.emulators || {};
for (const [name, port] of Object.entries({ hub: 4400, logging: 4500, eventarc: 9299, tasks: 9499 })) {
  config.emulators[name] = config.emulators[name] || { port };
}
const ports = {};
for (const [name, value] of Object.entries(config.emulators)) {
  if (value && typeof value === "object" && typeof value.port === "number") {
    value.port += offset;
    ports[name] = value.port;
  }
}
(async () => {
  // Node's fetch rejects the Fetch spec's blocked ports without connecting.
  const blocked = [];
  for (const [name, port] of Object.entries(ports)) {
    const error = await fetch(`http://127.0.0.1:${port}/`, { signal: AbortSignal.timeout(10000) }).then(() => null, (e) => e);
    if (error?.cause?.message === "bad port") blocked.push(`${name}=${port}`);
  }
  if (blocked.length) {
    console.error(`port offset ${offset} puts ${blocked.join(", ")} on a port Node fetch refuses; choose another offset`);
    process.exit(2);
  }
  fs.writeFileSync(out, JSON.stringify(config, null, 2));
  fs.writeFileSync(
    portsFile,
    `FIRESTORE_PORT=${ports.firestore}\nAUTH_PORT=${ports.auth}\nFUNCTIONS_PORT=${ports.functions}\n`,
  );
})();
NODE

# shellcheck disable=SC1090
. "$PORTS_FILE"

# shellcheck source=lib/emulator-lease.sh
. "$SCRIPT_DIR/lib/emulator-lease.sh"
# shellcheck source=../dev/emulator-discovery-timeout.sh
. "$REPO_DIR/scripts/dev/emulator-discovery-timeout.sh"
emulator_lease_take "$OFFSET" "functions emulator suite" "$AUTH_PORT" "$FIRESTORE_PORT" "$FUNCTIONS_PORT" || exit 2

printf -v TEST_ARGS ' %q' ${NODE_FLAGS[@]+"${NODE_FLAGS[@]}"} "${TESTS[@]}"
printf -v WARM_ARGS ' %q' "$SCRIPT_DIR/warm-emulator-triggers.js" "$EMULATOR_LOG" "$PROJECT"
EMULATOR_ENV="env FIRESTORE_EMULATOR_HOST=127.0.0.1:$FIRESTORE_PORT FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:$AUTH_PORT FUNCTIONS_EMULATOR_HOST=127.0.0.1:$FUNCTIONS_PORT PARENTODO_EMULATOR_LOG=$EMULATOR_LOG"
LATER_RUN=""
if [[ ${#LATER_TESTS[@]} -gt 0 ]]; then
  # The later files write, purge and anonymize the same kinds of documents, and the triggers they fire run after
  # their writes, sometimes after the test that wrote them ends. Each later file therefore runs in its own
  # node --test call, with a wait for the emulator to go quiet between them: a trigger still running when the next
  # file starts made the deleteAccount callable return inProgress (row 5 failed on 2026-12-01 and 2026-12-02 on
  # different tests of account-deletion.integration.test.js).
  LATER_ARGS=""
  if [[ ${#NODE_FLAGS[@]} -gt 0 ]]; then printf -v LATER_ARGS ' %q' ${NODE_FLAGS[@]+"${NODE_FLAGS[@]}"}; fi
  printf -v QUIET_ARGS ' %q' "$SCRIPT_DIR/wait-emulator-quiet.js" "$EMULATOR_LOG"
  later_loop='first=$?'
  for later in "${LATER_TESTS[@]}"; do
    printf -v later_one ' %q' "$later"
    later_loop+="; $EMULATOR_ENV node --test$LATER_ARGS$later_one || first=1; $EMULATOR_ENV node$QUIET_ARGS >/dev/null 2>&1 || true"
  done
  # Both groups run even when the first fails; the exit status fails when either did.
  LATER_RUN="; ${later_loop}; exit \$first"
fi
cd "$REPO_DIR"
# The cold function worker load limit every emulator start gets (450 s floor): see scripts/dev/emulator-discovery-timeout.sh.
FUNCTIONS_DISCOVERY_TIMEOUT="$(emulator_functions_discovery_timeout)" firebase emulators:exec \
  --config "$CONFIG" \
  --only auth,firestore,functions \
  --project "$PROJECT" \
  "cd functions && $EMULATOR_ENV node$WARM_ARGS && $EMULATOR_ENV node --test$TEST_ARGS$LATER_RUN" | tee "$EMULATOR_LOG"
completed=true
