const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "trim-simulators.sh");

const IDLE_UDID = "11111111-2222-3333-4444-555555555555";
const BOOTED_UDID = "66666666-7777-8888-9999-000000000000";
const LEASED_UDID = "aaaaaaaa-1111-1111-1111-111111111111";
const FRESH_UDID = "bbbbbbbb-1111-1111-1111-111111111111";

const SIMCTL_JSON = {
  devices: {
    "com.apple.CoreSimulator.SimRuntime.iOS-27-3": [
      { udid: IDLE_UDID, name: "iPhone 18 Pro", state: "Shutdown", isAvailable: true },
      { udid: BOOTED_UDID, name: "iPhone Duo", state: "Booted", isAvailable: true },
      { udid: LEASED_UDID, name: "iPhone Leased", state: "Shutdown", isAvailable: true },
      { udid: FRESH_UDID, name: "iPhone Fresh", state: "Shutdown", isAvailable: true },
    ],
  },
};

function makeFixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "trim-sims-test-"));
  const bin = path.join(root, "bin");
  const state = path.join(root, "state");
  const devices = path.join(root, "devices");
  fs.mkdirSync(bin);
  fs.mkdirSync(path.join(state, "slot-1"), { recursive: true });
  fs.writeFileSync(path.join(state, "slot-1", "simulator"), `${LEASED_UDID}\n`);
  fs.writeFileSync(path.join(root, "simctl.json"), JSON.stringify(SIMCTL_JSON));
  const calls = path.join(root, "calls.log");
  fs.writeFileSync(
    path.join(bin, "xcrun"),
    `#!/bin/bash
case "$*" in
  "simctl list devices --json") cat "$SIMCTL_JSON" ;;
  "simctl erase "*|"simctl delete "*) printf '%s\\n' "$*" >> "$SIMCTL_CALLS" ;;
esac
exit 0
`,
    { mode: 0o755 },
  );

  const old = new Date(Date.now() - 12 * 60 * 60 * 1000);
  const fresh = new Date();
  for (const [udid, when] of [[IDLE_UDID, old], [BOOTED_UDID, old], [LEASED_UDID, old], [FRESH_UDID, fresh]]) {
    const data = path.join(devices, udid, "data");
    fs.mkdirSync(data, { recursive: true });
    fs.utimesSync(data, when, when);
  }

  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return { root, bin, state, devices, calls, simctl: path.join(root, "simctl.json") };
}

function run(fixture, args) {
  return spawnSync("bash", [scriptPath, ...args], {
    encoding: "utf8",
    env: {
      ...process.env,
      PATH: `${fixture.bin}${path.delimiter}${process.env.PATH}`,
      PARENTODO_BUILD_SLOT_STATE_DIR: fixture.state,
      PARENTODO_SIM_DEVICES_DIR: fixture.devices,
      FAKE_SIMCTL_JSON: fixture.simctl,
      SIMCTL_JSON: fixture.simctl,
      SIMCTL_CALLS: fixture.calls,
    },
  });
}

test("a dry run lists the idle device and erases nothing", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, []);

  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, new RegExp(`would erase iPhone 18 Pro \\(${IDLE_UDID}\\)`));
  assert.equal(fs.existsSync(fixture.calls), false, "dry run must not touch simctl");
});

test("booted, leased and recently used devices are kept", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, []);

  assert.match(result.stdout, new RegExp(`keep  iPhone Duo \\(${BOOTED_UDID}\\): booted`));
  assert.match(result.stdout, new RegExp(`keep  iPhone Leased \\(${LEASED_UDID}\\): leased by a live build`));
  assert.match(result.stdout, new RegExp(`keep  iPhone Fresh \\(${FRESH_UDID}\\): used within 6h`));
  assert.doesNotMatch(result.stdout, /would erase iPhone Duo|would erase iPhone Leased|would erase iPhone Fresh/);
});

test("--force erases only the selected device", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["--force"]);

  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(fixture.calls, "utf8").trim(), `simctl erase ${IDLE_UDID}`);
  assert.match(result.stdout, /erased iPhone 18 Pro/);
  assert.match(result.stdout, /free space \d+ GB -> \d+ GB/);
});

test("a tighter idle window selects a device the default window keeps", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["--idle", "0"]);

  assert.match(result.stdout, new RegExp(`would erase iPhone Fresh \\(${FRESH_UDID}\\)`));
});

test("an unleased but booted device is never erased even with --force", (t) => {
  const fixture = makeFixture(t);
  run(fixture, ["--force"]);
  const calls = fs.readFileSync(fixture.calls, "utf8");

  assert.doesNotMatch(calls, new RegExp(BOOTED_UDID));
  assert.doesNotMatch(calls, new RegExp(LEASED_UDID));
});
