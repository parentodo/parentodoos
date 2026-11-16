const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const libSource = path.join(__dirname, "emulator-lib.sh");

// A lane once kept an exported PARENTODO_EMULATOR_PORT_OFFSET after its build-slot lease was reclaimed, started its
// emulator stack on the offset a gate had leased, and made the gate abort. require_live_lease is the guard.
function makeFixture(t, statusJson) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-lib-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));

  const devDir = path.join(root, "scripts", "dev");
  const buildDir = path.join(root, "scripts", "build");
  fs.mkdirSync(devDir, { recursive: true });
  fs.mkdirSync(buildDir, { recursive: true });
  fs.copyFileSync(libSource, path.join(devDir, "emulator-lib.sh"));
  if (fs.existsSync(path.join(__dirname, "emulator-ports.sh"))) fs.copyFileSync(path.join(__dirname, "emulator-ports.sh"), path.join(devDir, "emulator-ports.sh"));

  const fakeSlot = path.join(buildDir, "build-slot.sh");
  fs.writeFileSync(
    fakeSlot,
    `#!/bin/bash\nprintf '%s\\n' '${statusJson.replace(/'/g, "'\\''")}'\n`,
    { mode: 0o755 },
  );
  return path.join(devDir, "emulator-lib.sh");
}

function callGuard(libPath, env) {
  const command = `set -euo pipefail
source ${JSON.stringify(libPath)}
_emu_log() { printf 'LOG %s\\n' "$1"; }
if require_live_lease; then printf 'RESULT pass\\n'; else printf 'RESULT refused\\n'; fi`;
  const base = { ...process.env };
  for (const key of ["PARENTODO_EMULATOR_PORT_OFFSET", "BUILD_SLOT", "PARENTODO_EMULATORS_ALLOW_STALE_LEASE"]) {
    delete base[key];
  }
  return spawnSync("bash", ["-c", command], { encoding: "utf8", env: { ...base, ...env } });
}

const leasedAt10 = JSON.stringify({
  max: 2,
  slots: [
    { index: 1, state: "leased", pid: 111, offset: 10, simulator: "UDID-A" },
    { index: 2, state: "free" },
  ],
});

const bothFree = JSON.stringify({ max: 2, slots: [{ index: 1, state: "free" }, { index: 2, state: "free" }] });

const leasedAtOtherOffset = JSON.stringify({
  max: 2,
  slots: [{ index: 1, state: "leased", pid: 111, offset: 20, simulator: "UDID-A" }],
});

test("an unoffset run needs no lease", (t) => {
  const lib = makeFixture(t, bothFree);
  const result = callGuard(lib, {});
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT pass/);
});

test("offset 0 keeps working without any lease", (t) => {
  const lib = makeFixture(t, bothFree);
  const result = callGuard(lib, { PARENTODO_EMULATOR_PORT_OFFSET: "0" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT pass/);
});

test("an offset without a build slot is refused", (t) => {
  const lib = makeFixture(t, leasedAt10);
  const result = callGuard(lib, { PARENTODO_EMULATOR_PORT_OFFSET: "10" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT refused/);
  assert.match(result.stdout, /does not hold port offset 10/);
});

test("an offset whose slot was reclaimed is refused", (t) => {
  const lib = makeFixture(t, bothFree);
  const result = callGuard(lib, { PARENTODO_EMULATOR_PORT_OFFSET: "10", BUILD_SLOT: "1" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT refused/);
  assert.match(result.stdout, /does not hold port offset 10/);
});

test("an offset leased by a different slot value is refused", (t) => {
  const lib = makeFixture(t, leasedAtOtherOffset);
  const result = callGuard(lib, { PARENTODO_EMULATOR_PORT_OFFSET: "10", BUILD_SLOT: "1" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT refused/);
});

test("a live lease holding this offset passes", (t) => {
  const lib = makeFixture(t, leasedAt10);
  const result = callGuard(lib, { PARENTODO_EMULATOR_PORT_OFFSET: "10", BUILD_SLOT: "1" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT pass/);
});

test("the explicit override still starts from a stale env", (t) => {
  const lib = makeFixture(t, bothFree);
  const result = callGuard(lib, {
    PARENTODO_EMULATOR_PORT_OFFSET: "10",
    BUILD_SLOT: "1",
    PARENTODO_EMULATORS_ALLOW_STALE_LEASE: "1",
  });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /RESULT pass/);
});

function scopePaths(lib, repoDir, env) {
  const command = `set -euo pipefail
source ${JSON.stringify(lib)}
_emu_init_scope ${JSON.stringify(repoDir)}
printf '%s\\n' "$EMU_STATE_DIR" "$EMU_LOCK_DIR" "$EMU_PID_FILE" "$EMU_FIREBASE_CONFIG"`;
  const base = { ...process.env };
  delete base.PARENTODO_EMULATOR_PORT_OFFSET;
  const result = spawnSync("bash", ["-c", command], { encoding: "utf8", env: { ...base, ...env } });
  assert.equal(result.status, 0, result.stderr);
  const [stateDir, lockDir, pidFile, firebaseConfig] = result.stdout.trim().split("\n");
  return { stateDir, lockDir, pidFile, firebaseConfig };
}

test("two slot offsets in one worktree get separate emulator state", (t) => {
  const lib = makeFixture(t, bothFree);
  const repo = path.dirname(path.dirname(path.dirname(lib)));
  const a = scopePaths(lib, repo, { PARENTODO_EMULATOR_PORT_OFFSET: "10" });
  const b = scopePaths(lib, repo, { PARENTODO_EMULATOR_PORT_OFFSET: "20" });
  for (const key of Object.keys(a)) assert.notEqual(a[key], b[key], key);
  assert.match(a.stateDir, /-o10$/);
  assert.match(b.stateDir, /-o20$/);
});

test("an unset offset keeps the per-worktree state paths", (t) => {
  const lib = makeFixture(t, bothFree);
  const repo = path.dirname(path.dirname(path.dirname(lib)));
  const paths = scopePaths(lib, repo, {});
  assert.match(paths.stateDir, /^\/tmp\/parentodo-emulators-[^/]+$/);
  assert.doesNotMatch(paths.stateDir, /-o\d+$/);
  assert.equal(paths.lockDir, `${paths.stateDir}.lock`);
  assert.doesNotMatch(paths.firebaseConfig, /-o\d+\.json$/);
});

// Two suites started at once on offsets 10 and 20 both bound the default eventarc port 9299 and the second died.
// Every port a suite opens, including the ones firebase.json leaves at Firebase's defaults, must be unique per offset.
const FIREBASE_DEFAULT_PORTS = { hub: 4400, logging: 4500, eventarc: 9299, tasks: 9499, firestoreWebsocket: 9150 };

// WHATWG fetch "bad ports": Node's fetch refuses them, so an emulator there fails every HTTP call (offset 60 put
// functions on 5061). Copied from the spec on purpose, so the test does not trust the lib's own list.
const BAD_PORTS = new Set([1, 7, 9, 11, 13, 15, 17, 19, 20, 21, 22, 23, 25, 37, 42, 43, 53, 69, 77, 79, 87, 95, 101, 102,
  103, 104, 109, 110, 111, 113, 115, 117, 119, 123, 135, 137, 139, 143, 161, 179, 389, 427, 465, 512, 513, 514, 515, 526,
  530, 531, 532, 540, 548, 554, 556, 563, 587, 601, 636, 989, 990, 993, 995, 1719, 1720, 1723, 2049, 3659, 4045, 4190,
  5060, 5061, 6000, 6566, 6665, 6666, 6667, 6668, 6669, 6679, 6697, 10080]);
const DEFAULT_SUITE_PORTS = { auth: 9099, firestore: 8080, functions: 5001, ui: 4000, ...FIREBASE_DEFAULT_PORTS };

function usableOffsets(lib) {
  const result = spawnSync("bash", ["-c", `source ${JSON.stringify(lib)}; emu_usable_offsets`], { encoding: "utf8", timeout: 10000 });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim().split(/\s+/).map(Number);
}

// Review L4: offsets 200 and 400 put auth on 9299/9499 and ui on 4400, the default suite's eventarc, tasks and hub.
test("no usable offset shares a port with another offset or the default suite, or lands on a bad port", { timeout: 30000 }, (t) => {
  const lib = makeFixture(t, bothFree);
  const repo = path.dirname(path.dirname(path.dirname(lib)));
  fs.writeFileSync(path.join(repo, "firebase.json"), JSON.stringify({ emulators: { auth: { port: 9099 }, ui: { enabled: true } } }));
  const offsets = usableOffsets(lib);
  assert.ok(offsets.length >= 10, `only ${offsets.length} usable offsets`);
  assert.ok(!offsets.includes(60), "offset 60 puts functions on bad port 5061");
  const command = `set -euo pipefail
source ${JSON.stringify(lib)}
for offset in ${offsets.join(" ")}; do
  _EMU_SCOPE_READY=false PARENTODO_EMULATOR_PORT_OFFSET=$offset _emu_init_scope ${JSON.stringify(repo)}
  _emu_write_config ${JSON.stringify(repo)}
  printf '%s %s\\n' "$offset" "$(tr -d '\\n' < "$EMU_FIREBASE_CONFIG")"
done`;
  const base = { ...process.env };
  delete base.PARENTODO_EMULATOR_PORT_OFFSET;
  const result = spawnSync("bash", ["-c", command], { encoding: "utf8", env: base });
  assert.equal(result.status, 0, result.stderr);
  const owner = new Map(Object.entries(DEFAULT_SUITE_PORTS).map(([name, port]) => [port, `default ${name}`]));
  for (const line of result.stdout.trim().split("\n")) {
    const [offset, json] = [line.slice(0, line.indexOf(" ")), line.slice(line.indexOf(" ") + 1)];
    const emulators = JSON.parse(json).emulators;
    const ports = { ...FIREBASE_DEFAULT_PORTS };
    for (const [name, value] of Object.entries(emulators)) if (value.port) ports[name] = value.port;
    if (emulators.firestore?.websocketPort) ports.firestoreWebsocket = emulators.firestore.websocketPort;
    for (const [name, port] of Object.entries(ports)) {
      assert.ok(!BAD_PORTS.has(port), `offset ${offset} ${name} port ${port} is a fetch bad port`);
      assert.ok(!owner.has(port), `offset ${offset} ${name} port ${port} is also ${owner.get(port)}`);
      owner.set(port, `offset ${offset} ${name}`);
    }
  }
  assert.equal(owner.size, (offsets.length + 1) * 9);
});

test("the per-worktree fallback offset is always a usable one", { timeout: 30000 }, (t) => {
  const lib = makeFixture(t, bothFree);
  const usable = new Set(usableOffsets(lib));
  const result = spawnSync("bash", ["-c", `source ${JSON.stringify(lib)}; for i in $(seq 1 300); do _emu_port_offset "wt-lane-$i"; echo; done`], { encoding: "utf8", timeout: 20000 });
  assert.equal(result.status, 0, result.stderr);
  for (const offset of result.stdout.trim().split("\n").map(Number)) assert.ok(usable.has(offset), `fallback offset ${offset} is not usable`);
});
