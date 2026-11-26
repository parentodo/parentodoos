#!/bin/bash
# The emulator config and Rules check behind emulator-lib.sh. Sourced by it; not run directly.
# Reads EMU_PORT_OFFSET, EMU_FIREBASE_CONFIG and the EMU_*_PORT values that emulator-lib.sh sets.

# firebase.json lists three Firestore databases, and firebase-tools loads no rules for a
# multi-database config. Every suite therefore starts from a copy that keeps only the
# (default) database, the one the app uses against emulators, so firestore.rules applies.
_emu_write_config() {
  local repo_dir="$1"
  node - "$repo_dir/firebase.json" "$EMU_FIREBASE_CONFIG" "$EMU_PORT_OFFSET" \
    "$EMU_AUTH_PORT" "$EMU_FIRESTORE_PORT" "$EMU_FUNCTIONS_PORT" "$EMU_UI_PORT" \
    "$EMU_HUB_PORT" "$EMU_LOGGING_PORT" "$EMU_EVENTARC_PORT" "$EMU_TASKS_PORT" "$EMU_FIRESTORE_WS_PORT" <<'NODE'
const fs = require('fs');
const [src, dst, offset, auth, firestore, functions, ui, hub, logging, eventarc, tasks, firestoreWs] = process.argv.slice(2);
const config = JSON.parse(fs.readFileSync(src, 'utf8'));
const databases = [config.firestore].flat().filter(Boolean);
const main = databases.find((db) => (db.database || '(default)') === '(default)');
if (!main || !main.rules) {
  console.error(`${src} has no (default) Firestore database with rules`);
  process.exit(1);
}
config.firestore = main;
config.emulators = config.emulators || {};
config.emulators.auth = { ...config.emulators.auth, port: Number(auth) };
config.emulators.firestore = { ...config.emulators.firestore, port: Number(firestore) };
config.emulators.functions = { ...config.emulators.functions, port: Number(functions) };
config.emulators.ui = { ...config.emulators.ui, port: Number(ui) };
// Offset 0 keeps Firebase's own ports for the emulators the app never dials.
if (Number(offset) !== 0) {
  config.emulators.firestore.websocketPort = Number(firestoreWs);
  for (const [name, port] of Object.entries({ hub, logging, eventarc, tasks })) {
    config.emulators[name] = { ...config.emulators[name], port: Number(port) };
  }
}
fs.writeFileSync(dst, JSON.stringify(config, null, 2) + '\n');
NODE
}

# A suite without firestore.rules accepts every client write, so a client write the
# rules deny passes every emulator test. An unauthenticated write must get 403.
emulator_rules_enforced() {
  local url status
  url="http://127.0.0.1:$EMU_FIRESTORE_PORT/v1/projects/parentodo-4e4c6/databases/(default)/documents/rulesProbe/probe-$$"
  status=$(curl -s -o /dev/null -w '%{http_code}' --max-time 50 -X PATCH \
    -H 'Content-Type: application/json' -d '{"fields":{}}' "$url") || status="${status:-000}"
  case "$status" in
    403) return 0 ;;
    200)
      curl -s -o /dev/null --max-time 50 -X DELETE -H 'Authorization: Bearer owner' "$url" || true
      _emu_log "ERROR: The Firestore emulator on port $EMU_FIRESTORE_PORT accepted an unauthenticated write: firestore.rules is not loaded. A multi-database config (firebase.json) loads no rules; start the suite through start_or_reuse_emulators."
      return 1
      ;;
    *)
      _emu_log "ERROR: The Firestore emulator on port $EMU_FIRESTORE_PORT did not answer the Rules probe (HTTP $status)"
      return 1
      ;;
  esac
}
