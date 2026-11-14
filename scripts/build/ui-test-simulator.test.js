const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const id = "AAAAAAAA-1111-2222-3333-444444444444";
const duo = "BBBBBBBB-1111-2222-3333-444444444444";
const pro = {
  udid: id, name: "iPhone 18 Pro", state: "Booted", isAvailable: true,
  deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro",
};

function fixture(t, devices = [pro], viewer = true) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ui-simulator-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.copyFileSync(path.join(__dirname, "ui-test-simulator.js"), path.join(root, "ui-test-simulator.js"));
  for (const script of ["sim-guard.sh", "open-simulator-gui.sh"]) {
    fs.writeFileSync(path.join(root, script), "#!/bin/bash\nexit 0\n");
  }
  fs.writeFileSync(path.join(root, "devices.json"), JSON.stringify({ devices: { runtime: devices } }));
  fs.writeFileSync(path.join(root, "xcrun"), `#!/bin/bash
case "$1" in
  simctl) /bin/cat "$UI_DEVICES" ;;
  swift) exit ${viewer ? 0 : 1} ;;
  *) exit 99 ;;
esac
`, { mode: 0o755 });
  return (...args) => spawnSync(process.execPath, [path.join(root, "ui-test-simulator.js"), ...args], {
    encoding: "utf8", timeout: 10000,
    env: { ...process.env, PATH: `${root}:${process.env.PATH}`, UI_DEVICES: path.join(root, "devices.json") },
  });
}

test("select resolves the existing iPhone 18 Pro and rejects a caller's different device", (t) => {
  const run = fixture(t);
  assert.equal(run("select").stdout.trim(), id);
  assert.equal(run("select", id).status, 0);
  assert.equal(run("select", duo).status, 2);
});

for (const devices of [
  [],
  [{ ...pro, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" }],
  [pro, { ...pro, udid: duo }],
]) {
  test(`select refuses missing, renamed-type, or ambiguous devices: ${JSON.stringify(devices)}`, (t) => {
    assert.equal(fixture(t, devices)("select").status, 2);
  });
}

test("prepare refuses another booted simulator", (t) => {
  const run = fixture(t, [pro, { ...pro, name: "iPhone Duo", udid: duo }]);
  assert.equal(run("prepare", id).status, 2);
});

test("prepare refuses an unattached viewer even when the correct simulator is booted", (t) => {
  const result = fixture(t, [pro], false)("prepare", id);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /visible|viewer/);
});

test("prepare permits the single correct simulator only when its viewer passes", (t) => {
  assert.equal(fixture(t)("prepare", id).status, 0);
});

for (const destination of [
  `platform=iOS,id=${id}`,
  `platform=iOS Simulator,id=${duo}`,
  "platform=iOS Simulator,name=iPhone 18 Pro",
  `platform=iOS Simulator,id=${id},id=${duo}`,
]) {
  test(`destination refuses an unpinned or different target: ${destination}`, (t) => {
    assert.equal(fixture(t)("destination", destination).status, 2);
  });
}

test("destination accepts exactly the existing simulator UDID", (t) => {
  assert.equal(fixture(t)("destination", `platform=iOS Simulator,id=${id}`).status, 0);
});
