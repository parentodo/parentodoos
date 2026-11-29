// A local emulator stack takes the machine-wide lease of its port offset (scripts/verify/lib/emulator-lease.sh), the
// lease the functions and rules suites take, so two worktrees, or a stack and a suite, never start on one offset.
// The calling shell gives its copy of the lease to the firebase it starts: local-build's later children must not hold it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");

const libSource = path.join(__dirname, "emulator-lib.sh");
const leaseLib = path.join(__dirname, "..", "verify", "lib", "emulator-lease.sh");
const ALARM = ["-e", "alarm 600; exec @ARGV"];
const LIMIT = { timeout: 600000 };

function collect(child) {
  let output = "";
  child.stdout.on("data", (chunk) => { output += chunk; });
  child.stderr.on("data", (chunk) => { output += chunk; });
  return { output: () => output, closed: new Promise((resolve) => child.on("close", () => resolve(output))) };
}

// offset: PARENTODO_EMULATOR_PORT_OFFSET, unset for a worktree that chooses its own. held: an offset another run leases.
async function startStack(t, { offset, held }) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-lease-"));
  const repo = path.join(root, path.basename(root));
  const binDir = path.join(root, "bin");
  const leases = path.join(root, "leases");
  const ready = path.join(root, "ready");
  for (const dir of [repo, binDir, leases]) fs.mkdirSync(dir);
  fs.writeFileSync(path.join(repo, "firebase.json"), "{}\n");
  fs.writeFileSync(path.join(repo, ".firebaserc"), "{}\n");
  fs.writeFileSync(path.join(binDir, "lsof"), `#!/bin/bash
[ -f "$READY_FLAG" ] || exit 1
for arg in "$@"; do case "$arg" in -tiTCP:*) cat "$READY_FLAG"; exit 0 ;; esac; done
exit 1
`, { mode: 0o755 });
  fs.writeFileSync(path.join(binDir, "firebase"), `#!/bin/bash
echo "$$" > "$READY_FLAG"
echo "All emulators ready! It is now safe to connect your app."
exec /bin/sleep 600
`, { mode: 0o755 });
  const harness = path.join(root, "harness.sh");
  fs.writeFileSync(harness, `#!/bin/bash
set -euo pipefail
LOG_PREFIX="[lease-test]"
source "$1"
require_live_lease() { return 0; }
emulator_pid_is_owned() { return 0; }
emulator_rules_enforced() { return 0; }
_emu_ensure_function_deps() { :; }
_emu_write_config() { printf '{}\\n' > "$EMU_FIREBASE_CONFIG"; }
stop_emulator_pid() { kill "$1" 2>/dev/null || true; }
probe() { if bash -c '. "$LEASE_LIB"; emulator_lease_try "$1" probe' _ "$EMU_PORT_OFFSET"; then echo "$1=granted"; else echo "$1=refused"; fi; }
REPO="$(cd "$2" && pwd -P)"
( _emu_init_scope "$REPO"; rm -rf "$EMU_STATE_DIR" "$EMU_LOCK_DIR"; printf 'STATE_DIR=%s\\n' "$EMU_STATE_DIR" )
if start_or_reuse_emulators "$REPO"; then
  echo START=pass
  printf 'OFFSET=%s HASHED=%s\\n' "$(cat "$EMU_STATE_DIR/offset")" "$(_emu_port_offset "$EMU_SLUG")"
  if [ -e /dev/fd/196 ]; then echo FD196=open; else echo FD196=closed; fi
  probe RUNNING
  kill "$(cat "$READY_FLAG")"
  while kill -0 "$(cat "$READY_FLAG")" 2>/dev/null; do sleep 0.1; done
  probe STOPPED
else
  echo START=refused
fi
cleanup_emulators >/dev/null 2>&1 || true
`, { mode: 0o755 });

  const env = sealedEnv({ PATH: `${binDir}${path.delimiter}${process.env.PATH}`, READY_FLAG: ready, LEASE_LIB: leaseLib,
    PARENTODO_EMULATOR_LEASE_DIR: leases });
  delete env.PARENTODO_EMULATOR_PORT_OFFSET;
  delete env.PARENTODO_EMULATOR_STALL_SECONDS;
  if (offset !== undefined) env.PARENTODO_EMULATOR_PORT_OFFSET = String(offset);

  const groups = [];
  t.after(() => {
    for (const pid of groups) try { process.kill(-pid, "SIGKILL"); } catch {}
    if (fs.existsSync(ready)) try { process.kill(Number(fs.readFileSync(ready, "utf8")), "SIGKILL"); } catch {}
  });
  if (held !== undefined) {
    const holder = spawn("perl", [...ALARM, "bash", "-c", '. "$LEASE_LIB"; emulator_lease_try "$1" holder || exit 9; echo held; exec sleep 600', "_", String(held)],
      { env, detached: true, stdio: ["ignore", "pipe", "pipe"] });
    groups.push(holder.pid);
    const out = collect(holder);
    await new Promise((resolve, reject) => {
      holder.stdout.on("data", () => { if (/^held$/m.test(out.output())) resolve(); });
      holder.on("exit", (code) => reject(new Error("the holder exited " + code + " before it held the lease: " + out.output())));
    });
  }
  const child = spawn("perl", [...ALARM, "bash", harness, libSource, repo], { env, stdio: ["ignore", "pipe", "pipe"], detached: true });
  groups.push(child.pid);
  const output = await collect(child).closed;
  const stateDir = (output.match(/^STATE_DIR=(.*)$/m) || [])[1];
  t.after(() => {
    if (stateDir) {
      fs.rmSync(stateDir, { recursive: true, force: true });
      fs.rmSync(`${stateDir}.lock`, { recursive: true, force: true });
    }
    fs.rmSync(root, { recursive: true, force: true });
  });
  return { output, started: fs.existsSync(ready), field: (name) => (output.match(new RegExp(`\\b${name}=(\\w+)`)) || [])[1] };
}

test("a start on a build slot offset another run leases is refused before firebase runs", LIMIT, async (t) => {
  const result = await startStack(t, { offset: 30, held: 30 });
  assert.equal(result.field("START"), "refused", result.output);
  assert.equal(result.started, false, "firebase started on offset 30 while another run leased it: " + result.output);
  assert.match(result.output, /ERROR: .*port offset 30 .*\(holder, /, result.output);
});

test("a worktree whose default offset 0 another run leases moves to its own offset", LIMIT, async (t) => {
  const result = await startStack(t, { held: 0 });
  assert.equal(result.field("START"), "pass", result.output);
  assert.notEqual(result.field("HASHED"), "0", result.output);
  assert.equal(result.field("OFFSET"), result.field("HASHED"), "the stack started on the leased offset 0: " + result.output);
});

test("the started firebase holds the lease, and the calling shell does not", LIMIT, async (t) => {
  const result = await startStack(t, { offset: 30 });
  assert.equal(result.field("START"), "pass", result.output);
  assert.equal(result.field("RUNNING"), "refused", "the lease of offset 30 was free while its emulators ran: " + result.output);
  assert.equal(result.field("FD196"), "closed", "the calling shell kept the lease, so its later children would too: " + result.output);
  assert.equal(result.field("STOPPED"), "granted", "the lease stayed held after the emulators stopped: " + result.output);
});
