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
