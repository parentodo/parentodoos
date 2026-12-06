#!/bin/bash
# Runs the Firestore rules suite on offset ports, because the app's integration lane may hold
# 8080/9099 with its own emulator suite. Two lanes' gates run it at once, so each run leases a free
# offset: 300 when free, else the next of RULES_OFFSETS (run-rules-suite.test.js checks that their
# ports meet no other emulator set). --port-offset N waits for the lease on N alone.
#
# Usage: ./scripts/verify/run-rules-suite.sh [--port-offset N]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OFFSET=300
FIXED_OFFSET=false
RULES_OFFSETS=(300 310 330 340 360 370 380 390)
PROJECT="${PARENTODO_RULES_PROJECT:-parentodo-4e4c6}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port-offset) OFFSET="${2:?--port-offset needs a number}"; FIXED_OFFSET=true; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

BASE_CONFIG="$REPO_DIR/firebase.rules-test.json"
[[ -f "$BASE_CONFIG" ]] || { echo "missing $BASE_CONFIG" >&2; exit 2; }

WORK_DIR="$(mktemp -d /tmp/parentodo-rules-suite.XXXXXX)"
CONFIG="$WORK_DIR/firebase.rules-test.json"
completed=false; trap 'exit_status=$?; rm -rf "$WORK_DIR"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0

# write_config <offset>: the config and ports.env (FIRESTORE_PORT, AUTH_PORT, ALL_PORTS) for that offset.
write_config() {
node - "$BASE_CONFIG" "$CONFIG" "$WORK_DIR/ports.env" "$1" "$REPO_DIR" <<'NODE'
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
  `FIRESTORE_PORT=${ports.firestore}\nAUTH_PORT=${ports.auth}\nALL_PORTS="${Object.values(ports).join(" ")}"\n`,
);
NODE
}

# Every emulator suite on this Mac leases its port offset through lib/emulator-lease.sh, so a rules suite never shares
# ports with another lane's rules suite or with a functions emulator suite. An emulator left running after its firebase
# was killed, or a run of an older copy of a suite that takes no lease, still holds ports, so a free lease whose ports
# are listening is given back and the next offset tried.
# shellcheck source=lib/emulator-lease.sh
. "$SCRIPT_DIR/lib/emulator-lease.sh"
LABEL="firestore rules suite"
command -v lsof >/dev/null || { echo "[$LABEL] cannot lease a port offset: lsof is not on PATH, so its ports cannot be checked." >&2; exit 2; }

# load_ports <offset>: writes that offset's config and reads FIRESTORE_PORT, AUTH_PORT and ALL_PORTS.
load_ports() {
  write_config "$1" || exit 2
  # shellcheck disable=SC1090
  . "$WORK_DIR/ports.env"
}

if [ "$FIXED_OFFSET" = true ]; then
  load_ports "$OFFSET"
  emulator_lease_take "$OFFSET" "$LABEL" $ALL_PORTS || exit 2
else
  WAIT_SECONDS="${PARENTODO_EMULATOR_LEASE_WAIT_SECONDS:-18000}"
  POLL_SECONDS="${PARENTODO_EMULATOR_LEASE_POLL_SECONDS:-15}" # bound-ok: poll interval between offset checks, limits no work
  began=$SECONDS
  leased=false
  while :; do
    for OFFSET in "${RULES_OFFSETS[@]}"; do
      emulator_lease_try "$OFFSET" "$LABEL" || continue
      load_ports "$OFFSET"
      if [ -z "$(emulator_lease_listener $ALL_PORTS)" ]; then leased=true; break; fi
      emulator_lease_drop
    done
    [ "$leased" = false ] || break
    if [ $((SECONDS - began)) -ge "$WAIT_SECONDS" ]; then
      echo "[$LABEL] gave up after ${WAIT_SECONDS}s: every rules suite offset (${RULES_OFFSETS[*]}) is leased or its ports are in use. Retry once a run ends, or set PARENTODO_EMULATOR_LEASE_WAIT_SECONDS." >&2
      exit 2
    fi
    echo "[$LABEL] every offset (${RULES_OFFSETS[*]}) is leased or in use; waited $((SECONDS - began))s of ${WAIT_SECONDS}s" >&2
    sleep "$POLL_SECONDS"
  done
fi
echo "[$LABEL] port offset $OFFSET (auth $AUTH_PORT, firestore $FIRESTORE_PORT)" >&2

cd "$REPO_DIR"
completed=true; exec env \
  FIRESTORE_EMULATOR_HOST="127.0.0.1:$FIRESTORE_PORT" \
  FIREBASE_AUTH_EMULATOR_HOST="127.0.0.1:$AUTH_PORT" \
  firebase emulators:exec \
  --config "$CONFIG" \
  --only auth,firestore \
  --project "$PROJECT" \
  "node scripts/verify/test-firestore-rules.js"
