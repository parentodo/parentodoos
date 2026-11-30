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

// mode: "slow" logs a new line every 5 s for 90 s, then is ready; "silent" logs once and then nothing; "spam" logs the
// same line every second and is never ready (both first wait FIRST_LINE_DELAY, as a fork on a loaded imac did); "mute" never writes a line;
// "exits" logs once and exits 1. stall: PARENTODO_EMULATOR_STALL_SECONDS,
// unset for the default. staleLock: a lock dir that many seconds old with no holder file, left by a start KILLed
// between its mkdir and its holder write.
function startSuite(t, { mode, stall, staleLock }) {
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
    /bin/sleep "$FIRST_LINE_DELAY"
    echo "i  functions: Loading functions definitions"
    exec /bin/sleep 600 ;;
  spam)
    /bin/sleep "$FIRST_LINE_DELAY"
    while :; do echo "i  functions: Loading functions definitions"; /bin/sleep 1; done ;;
  mute)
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
# The start's stall window opens once the fake emulator has written its first line, so the stall cases test a quiet
# log and not a slow fork: on a loaded imac that line came after a 3 s window had already run out (issue 121).
eval "_emu_window_start() $(declare -f _emu_progress_reset | tail -n +2)"
_emu_progress_reset() {
  local pid
  pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
  while [ "$STUB_MODE" != mute ] && [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ ! -s "$EMU_LOG_FILE" ]; do /bin/sleep 0.1; done
  _emu_window_start
}
REPO="$(cd "$2" && pwd -P)"
( _emu_init_scope "$REPO"; rm -rf "$EMU_STATE_DIR" "$EMU_LOCK_DIR"; printf 'STATE_DIR=%s\\n' "$EMU_STATE_DIR"
  if [ -n "$STALE_LOCK" ]; then
    mkdir -p "$EMU_LOCK_DIR"
    touch -t "$(date -r $(( $(date +%s) - STALE_LOCK )) +%Y%m%d%H%M.%S)" "$EMU_LOCK_DIR"
  fi )
if start_or_reuse_emulators "$REPO"; then echo START=pass; else echo START=refused; fi
cleanup_emulators >/dev/null 2>&1 || true
`, { mode: 0o755 });
  const env = { ...process.env, PATH: `${binDir}${path.delimiter}${process.env.PATH}`, PARENTODO_EMULATOR_PORT_OFFSET: "10",
    PARENTODO_EMULATOR_LEASE_DIR: root, STUB_MODE: mode, READY_FLAG: ready, FIRST_LINE_DELAY: String(FIRST_LINE_DELAY), STALE_LOCK: staleLock === undefined ? "" : String(staleLock) };
  delete env.PARENTODO_EMULATOR_STALL_SECONDS;
  if (stall !== undefined) env.PARENTODO_EMULATOR_STALL_SECONDS = String(stall);
  return new Promise((resolve) => {
    // Its own process group, so a case that times out (t.signal) KILLs the harness and every stub it started.
    const child = spawn("bash", [harness, libSource, repo], { env, stdio: ["ignore", "pipe", "pipe"], detached: true });
    const stop = () => { try { process.kill(-child.pid, "SIGKILL"); } catch {} };
    t.signal.addEventListener("abort", stop, { once: true });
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

// Each case has a wide limit (owner order 2026-11-26) only so that a start that waits forever fails instead of hanging.
const LIMIT = { timeout: 600000 };
// Longer than the 3 s stall window of the two stall cases (issue 121).
const FIRST_LINE_DELAY = 5;

test("a start that takes 90 s while its log keeps growing is waited for and passes", LIMIT, async (t) => {
  const result = await startSuite(t, { mode: "slow" });
  assert.equal(result.start, "pass", result.output);
  assert.match(result.output, /Emulators ready/, result.output);
  assert.doesNotMatch(result.output, /ERROR/, result.output);
});

test("a start whose log stops changing fails as stalled and names the last log line", LIMIT, async (t) => {
  const result = await startSuite(t, { mode: "silent", stall: 3 });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /ERROR: Emulators are not ready and the last line of \S+emulators\.log has not changed for 3s, so the start is stalled; stopping it\. Its last log line: i {2}functions: Loading functions definitions/, result.output);
  assert.match(result.output, /stopped \d+/, "the stalled emulator was not stopped");
});

// An emulator that repeats one line is not making progress: when any write counted, this start was waited for forever
// (review of a9876e79, killed by hand after 10 min).
test("a start whose log repeats one line fails as stalled and names that line", LIMIT, async (t) => {
  const result = await startSuite(t, { mode: "spam", stall: 3 });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /ERROR: Emulators are not ready and the last line of \S+emulators\.log has not changed for 3s, so the start is stalled; stopping it\. Its last log line: i {2}functions: Loading functions definitions/, result.output);
  assert.match(result.output, /stopped \d+/, "the stalled emulator was not stopped");
});

test("a start whose emulator never writes a line fails as stalled with an empty log", LIMIT, async (t) => {
  const result = await startSuite(t, { mode: "mute", stall: 3 });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /has not changed for 3s, so the start is stalled; stopping it\. Its last log line: <the log is empty>/, result.output);
  assert.match(result.output, /stopped \d+/, "the stalled emulator was not stopped");
});

test("a lock dir with no holder file is refused as stalled once it and the log are quiet, not waited on forever", LIMIT, async (t) => {
  const result = await startSuite(t, { mode: "slow", stall: 2, staleLock: 3600 });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /ERROR: emulator lock \S+ has been held by no recorded holder for \d+s and the last line of \S+ has not changed for 2s, so the start it guards is stalled/, result.output);
  assert.doesNotMatch(result.output, /Starting Firebase emulators/, result.output);
});

for (const bad of ["10m", "0", "010"]) {
  test(`a stall window of '${bad}' is refused at once and names the variable`, LIMIT, async (t) => {
    const result = await startSuite(t, { mode: "slow", stall: bad });
    assert.equal(result.start, "refused", result.output);
    assert.match(result.output, new RegExp(`ERROR: PARENTODO_EMULATOR_STALL_SECONDS='${bad}' is not a whole number of seconds above 0`), result.output);
    assert.doesNotMatch(result.output, /Starting Firebase emulators/, result.output);
  });
}

// A start that waited for the default stall window (600 s) instead of failing at once would end with the stalled
// error, which the case refutes; the case's own limit (1500 s) only catches a start that never ends.
test("a start whose emulator process exits fails at once and names the last log line", { timeout: 1500000 }, async (t) => {
  const result = await startSuite(t, { mode: "exits" });
  assert.equal(result.start, "refused", result.output);
  assert.match(result.output, /ERROR: Emulator process died before it was ready\. Its last log line: Error: the functions emulator could not load its code\. Check /, result.output);
  assert.doesNotMatch(result.output, /stalled/, result.output);
});
