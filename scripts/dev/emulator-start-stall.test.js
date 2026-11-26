// The emulator start wait is a stall check, not a wall-clock bound (owner order 2026-11-26): start_or_reuse_emulators
// waits while the emulator process lives and its log keeps changing, fails when the log has not changed for
// EMU_STALL_SECONDS (default 600), and fails at once when the process exits. Each error names the last log line.
// A fake firebase plays the emulator; a fake lsof reports the ports as listening once it says it is ready.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const test = require("node:test");

const libSource = path.join(__dirname, "emulator-lib.sh");

// mode: "slow" logs a line every 5 s for 90 s, then is ready; "silent" logs once and then nothing; "exits" logs once
// and exits 1. stall: PARENTODO_EMULATOR_STALL_SECONDS, unset for the default.
function startSuite(t, { mode, stall }) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-stall-"));
  const repo = path.join(root, path.basename(root));
  const binDir = path.join(root, "bin");
  const ready = path.join(root, "ready");
  fs.mkdirSync(repo);
  fs.mkdirSync(binDir);
  fs.writeFileSync(path.join(repo, "firebase.json"), "{}\n");
  fs.writeFileSync(path.join(repo, ".firebaserc"), "{}\n");
  fs.writeFileSync(path.join(binDir, "lsof"), `#!/bin/bash
[ -f "$READY_FLAG" ] || exit 1
for arg in "$@"; do case "$arg" in -tiTCP:*) echo "$(cat "$READY_FLAG")"; exit 0 ;; esac; done
exit 1
`, { mode: 0o755 });
  fs.writeFileSync(path.join(binDir, "firebase"), `#!/bin/bash
case "$STUB_MODE" in
  slow)
    for i in $(seq 1 18); do echo "i  functions: still loading ($((i * 5)) s)"; /bin/sleep 5; done
    echo "$$" > "$READY_FLAG"
    echo "All emulators ready! It is now safe to connect your app."
    exec /bin/sleep 600 ;;
  silent)
    echo "i  functions: Loading functions definitions"
    exec /bin/sleep 600 ;;
  exits)
    echo "Error: the functions emulator could not load its code"
    exit 1 ;;
esac
`, { mode: 0o755 });
  const harness = path.join(root, "harness.sh");
  fs.writeFileSync(harness, `#!/bin/bash
set -euo pipefail
LOG_PREFIX="[stall-test]"
source "$1"
require_live_lease() { return 0; }
emulator_pid_is_owned() { return 0; }
emulator_rules_enforced() { return 0; }
_emu_ensure_function_deps() { :; }
_emu_write_config() { printf '{}\\n' > "$EMU_FIREBASE_CONFIG"; }
stop_emulator_pid() { pkill -P "$1" 2>/dev/null || true; kill "$1" 2>/dev/null || true; echo "stopped $1"; }
REPO="$(cd "$2" && pwd -P)"
( _emu_init_scope "$REPO"; rm -rf "$EMU_STATE_DIR" "$EMU_LOCK_DIR"; printf 'STATE_DIR=%s\\n' "$EMU_STATE_DIR" )
if start_or_reuse_emulators "$REPO"; then echo START=pass; else echo START=refused; fi
cleanup_emulators >/dev/null 2>&1 || true
`, { mode: 0o755 });
  const env = { ...process.env, PATH: `${binDir}${path.delimiter}${process.env.PATH}`, PARENTODO_EMULATOR_PORT_OFFSET: "10",
    STUB_MODE: mode, READY_FLAG: ready };
  delete env.PARENTODO_EMULATOR_STALL_SECONDS;
  if (stall !== undefined) env.PARENTODO_EMULATOR_STALL_SECONDS = String(stall);
  return new Promise((resolve) => {
    const child = spawn("bash", [harness, libSource, repo], { env, stdio: ["ignore", "pipe", "pipe"] });
    let output = "";
    child.stdout.on("data", (chunk) => { output += chunk; });
    child.stderr.on("data", (chunk) => { output += chunk; });
    child.on("close", () => {
      const stateDir = (output.match(/^STATE_DIR=(.*)$/m) || [])[1];
      t.after(() => {
        if (stateDir) fs.rmSync(stateDir, { recursive: true, force: true });
        if (stateDir) fs.rmSync(`${stateDir}.lock`, { recursive: true, force: true });
        fs.rmSync(root, { recursive: true, force: true });
      });
      resolve({ start: (output.match(/^START=(\w+)$/m) || [])[1], output });
    });
  });
}

test("a start that takes 90 s while its log keeps growing is waited for and passes", async (t) => {
  const result = await startSuite(t, { mode: "slow" });
  assert.equal(result.start, "pass", result.output);
  assert.match(result.output, /Emulators ready/, result.output);
  assert.doesNotMatch(result.output, /ERROR/, result.output);
});

test("a start whose log stops changing fails as stalled and names the last log line", async (t) => {
  const result = await startSuite(t, { mode: "silent", stall: 3 });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /ERROR: Emulators are not ready and \S+emulators\.log has not changed for 3s, so the start is stalled; stopping it\. Its last log line: i {2}functions: Loading functions definitions/, result.output);
  assert.match(result.output, /stopped \d+/, "the stalled emulator was not stopped");
});

// A start that waited for the default stall window (600 s) instead of failing at once would end with the stalled
// error, which the case refutes; the case's own limit (1500 s) only catches a start that never ends.
test("a start whose emulator process exits fails at once and names the last log line", { timeout: 1500000 }, async (t) => {
  const result = await startSuite(t, { mode: "exits" });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /ERROR: Emulator process died before it was ready\. Its last log line: Error: the functions emulator could not load its code\. Check /, result.output);
  assert.doesNotMatch(result.output, /stalled/, result.output);
});
