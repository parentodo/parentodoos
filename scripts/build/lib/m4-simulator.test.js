// The one M4 guard (lib/m4-simulator.js and its shell entry points in lib/m4-simulator.sh), through the CLI and the shell
// functions that every simulator-picking script calls. scutil and xcrun are stubbed on PATH.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");

const DUO = "DDDDDDDD-0000-4000-8000-00000000D0D0";
const TWELVE = "AAAAAAAA-1111-2222-3333-444444444444";
const device = (udid, name, type) => ({ udid, name, isAvailable: true, deviceTypeIdentifier: `com.apple.CoreSimulator.SimDeviceType.${type}` });

function fixture(t, devices, host = "Jasons-MacBook-Air") {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "m4-simulator-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.writeFileSync(path.join(root, "devices.json"), JSON.stringify({ devices: { runtime: devices } }));
  fs.writeFileSync(path.join(root, "scutil"), `#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo ${host}\n`, { mode: 0o755 });
  fs.writeFileSync(path.join(root, "xcrun"), `#!/bin/bash\necho "$*" >> ${root}/xcrun.log\n[ "$1" = simctl ] && exec /bin/cat ${root}/devices.json\nexit 99\n`, { mode: 0o755 });
  const env = { ...process.env, PATH: `${root}:${process.env.PATH}` };
  const cli = (...args) => spawnSync(process.execPath, [path.join(__dirname, "m4-simulator.js"), ...args], { encoding: "utf8", env });
  const shell = (script) => spawnSync("bash", ["-c", `set -euo pipefail; source ${JSON.stringify(path.join(__dirname, "m4-simulator.sh"))}; ${script}`], { encoding: "utf8", env });
  const listed = () => fs.existsSync(path.join(root, "xcrun.log"));
  return { cli, shell, listed };
}

test("on the M4 an empty request becomes the Duo, the Duo passes, and any other device is refused with the Duo in the Fix", (t) => {
  const { cli, shell } = fixture(t, [device(TWELVE, "iPhone 12", "iPhone-12"), device(DUO, "iPhone Duo", "iPhone-Duo")]);
  assert.equal(cli("simulator", "demo").stdout.trim(), DUO);
  assert.equal(cli("simulator", "demo", DUO).stdout.trim(), DUO);
  const refused = cli("simulator", "demo", TWELVE);
  assert.equal(refused.status, 2);
  assert.equal(refused.stderr.trim(), `demo: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${TWELVE} is iPhone 12. Fix: set PARENTODO_SIMULATOR_ID=${DUO} (the iPhone Duo), or leave it unset so the Duo is picked, then run the same command again`);
  assert.equal(shell('m4_simulator demo ""').stdout.trim(), DUO);
  assert.equal(shell(`m4_simulator demo ${TWELVE} || echo "exit $?"`).stdout.trim(), "exit 2");
});

test("on the M4 a destination must be generic or name the Duo by id", (t) => {
  const { cli, shell } = fixture(t, [device(TWELVE, "iPhone 12", "iPhone-12"), device(DUO, "iPhone Duo", "iPhone-Duo")]);
  assert.equal(cli("destination", "demo", `platform=iOS Simulator,id=${DUO}`).status, 0);
  assert.equal(cli("destination", "demo", "generic/platform=iOS Simulator").status, 0);
  assert.equal(cli("destination", "demo", `platform=iOS Simulator,id=${TWELVE}`).status, 2);
  const byName = cli("destination", "demo", "platform=iOS Simulator,name=iPhone Duo");
  assert.equal(byName.status, 2);
  assert.match(byName.stderr, new RegExp(`the destination 'platform=iOS Simulator,name=iPhone Duo' names a simulator by name, not by id\\. Fix: pass -destination 'platform=iOS Simulator,id=${DUO}' \\(the iPhone Duo\\), then run the same command again`));
  assert.equal(shell(`m4_destination demo "platform=iOS Simulator,name=iPhone 12" || echo "exit $?"`).stdout.trim(), "exit 2");
});

test("on the M4 with no Duo, or two, the Fix says what to do instead of naming one", (t) => {
  const none = fixture(t, [device(TWELVE, "iPhone 12", "iPhone-12")]).cli("simulator", "demo");
  assert.equal(none.status, 2);
  assert.match(none.stderr, /no available iPhone Duo simulator exists\. Fix: ask the owner to restore the iPhone Duo simulator/);
  const two = fixture(t, [device(DUO, "iPhone Duo", "iPhone-Duo"), device(TWELVE, "iPhone Duo 2", "iPhone-Duo")]).cli("simulator", "demo");
  assert.equal(two.status, 2);
  assert.match(two.stderr, new RegExp(`Fix: set PARENTODO_SIMULATOR_ID=<udid>, where <udid> is one of ${DUO} \\(iPhone Duo\\), ${TWELVE} \\(iPhone Duo 2\\), then run the same command again`));
});

test("a caller names its own way to choose the Duo in the Fix", (t) => {
  const { cli, shell } = fixture(t, [device(TWELVE, "iPhone 12", "iPhone-12"), device(DUO, "iPhone Duo", "iPhone-Duo")]);
  assert.match(cli("simulator", "rec", TWELVE, "pass --udid {udid}").stderr, new RegExp(`Fix: pass --udid ${DUO}, then run the same command again$`, "m"));
  assert.match(shell(`m4_destination val "platform=iOS Simulator,name=X" "pass --destination id={udid}"`).stderr, new RegExp(`Fix: pass --destination id=${DUO}, then run`));
});

test("off the M4 everything passes unchanged and no simulator list is read", (t) => {
  const { cli, shell, listed } = fixture(t, [device(TWELVE, "iPhone 12", "iPhone-12")], "Jasons-MacBook-Pro");
  assert.equal(cli("simulator", "demo", TWELVE).stdout.trim(), TWELVE);
  assert.equal(cli("simulator", "demo").stdout.trim(), "");
  assert.equal(cli("destination", "demo", "platform=iOS Simulator,name=iPhone 12").status, 0);
  assert.equal(shell(`m4_simulator demo ${TWELVE}; m4_destination demo "platform=iOS Simulator,name=X"; echo ok`).stdout, `${TWELVE}\nok\n`);
  assert.equal(listed(), false);
});
