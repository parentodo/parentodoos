#!/bin/bash
# Runs the Firestore rules suite on offset ports, because the app's integration lane may hold
# 8080/9099 with its own emulator suite. Two lanes' gates run it at once, so each run leases a free
# offset: 300 when free, else the next of RULES_OFFSETS (run-rules-suite.test.js checks that their
# ports meet no other emulator set). --port-offset N leases N alone and waits for it.
#
# Usage: ./scripts/verify/run-rules-suite.sh [--port-offset N]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OFFSET=300
RULES_OFFSETS=(300 310 330 340 360 370 380 390)
PROJECT="${PARENTODO_RULES_PROJECT:-parentodo-4e4c6}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port-offset) OFFSET="${2:?--port-offset needs a number}"; RULES_OFFSETS=("$OFFSET"); shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

BASE_CONFIG="$REPO_DIR/firebase.rules-test.json"
[[ -f "$BASE_CONFIG" ]] || { echo "missing $BASE_CONFIG" >&2; exit 2; }

WORK_DIR="$(mktemp -d /tmp/parentodo-rules-suite.XXXXXX)"
CONFIG="$WORK_DIR/firebase.rules-test.json"
trap 'rm -rf "$WORK_DIR"' EXIT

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

# The lease on an offset is a kernel flock on one machine-wide file, held on fd 197. The firebase CLI inherits that fd
# (its emulators do not: lsof on a real run shows only the node process), so the kernel drops the lease when firebase
# exits, after a normal exit, a failure or a SIGKILL alike. The file sits in /tmp, not $TMPDIR, which differs between
# agent sessions. An emulator left running after its firebase was killed, or a run of an older copy of this script that
# takes no lease, still holds ports, so a leased offset is also refused while any of its ports is listening.
LEASE_DIR="${PARENTODO_RULES_LEASE_DIR:-/tmp}"
lease_offset() {
  local lock="$LEASE_DIR/parentodo-rules-suite-offset-$1.lock" port
  exec 197>>"$lock" || return 1
  if ! perl -MFcntl=:flock -e 'open(my $f, ">&=", 197) or exit 2; flock($f, LOCK_EX | LOCK_NB) or exit 1'; then
    exec 197>&-
    return 1
  fi
  write_config "$1" || exit 2
  # shellcheck disable=SC1090
  . "$WORK_DIR/ports.env"
  for port in $ALL_PORTS; do
    if lsof -nP -tiTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
      exec 197>&-
      return 1
    fi
  done
  printf 'pid %s (%s)\n' "$$" "$PWD" > "$lock"
}

WAIT_SECONDS="${PARENTODO_RULES_LEASE_WAIT_SECONDS:-3600}"
POLL_SECONDS="${PARENTODO_RULES_LEASE_POLL_SECONDS:-5}"
began=$SECONDS
leased=false
while :; do
  for OFFSET in "${RULES_OFFSETS[@]}"; do
    if lease_offset "$OFFSET"; then leased=true; break; fi
  done
  [ "$leased" = false ] || break
  if [ $((SECONDS - began)) -ge "$WAIT_SECONDS" ]; then
    echo "[firestore rules suite] gave up after ${WAIT_SECONDS}s: every rules suite offset (${RULES_OFFSETS[*]}) is leased or its ports are in use. Retry once a run ends, or set PARENTODO_RULES_LEASE_WAIT_SECONDS." >&2
    exit 2
  fi
  echo "[firestore rules suite] every offset (${RULES_OFFSETS[*]}) is leased or in use; waited $((SECONDS - began))s of ${WAIT_SECONDS}s" >&2
  sleep "$POLL_SECONDS"
done
echo "[firestore rules suite] port offset $OFFSET (auth $AUTH_PORT, firestore $FIRESTORE_PORT)" >&2

# shellcheck source=lib/emulator-lease.sh
. "$SCRIPT_DIR/lib/emulator-lease.sh"
emulator_lease_take "$OFFSET" "firestore rules suite" || exit 2

cd "$REPO_DIR"
exec env \
  FIRESTORE_EMULATOR_HOST="127.0.0.1:$FIRESTORE_PORT" \
  FIREBASE_AUTH_EMULATOR_HOST="127.0.0.1:$AUTH_PORT" \
  firebase emulators:exec \
  --config "$CONFIG" \
  --only auth,firestore \
  --project "$PROJECT" \
  "node scripts/verify/test-firestore-rules.js"
