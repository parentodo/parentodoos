const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const crypto = require("node:crypto");

const id = "AAAAAAAA-1111-2222-3333-444444444444";
const duo = "BBBBBBBB-1111-2222-3333-444444444444";
const pro = {
  udid: id, name: "iPhone 12", state: "Booted", isAvailable: true,
  deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-12",
};

const poolId = "CCCCCCCC-1111-2222-3333-444444444444";
const third = "DDDDDDDD-1111-2222-3333-444444444444";
const pool = { ...pro, udid: poolId, name: "Pool iPhone 12 A" };
const other = (udid) => ({ ...pro, udid, name: "iPhone Duo", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" });
const wrongType = (udid) => ({ ...pro, udid, name: "iPhone 16 Pro", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro" });

// viewer: true passes at once, false never passes, a number N fails N times and then passes,
// "afterBoot" passes only once the device was booted again (Simulator.app was launched after its boot).
function fixture(t, devices = [pro], viewer = true) {
  const failures = viewer === true ? 0 : viewer === false || viewer === "afterBoot" ? 1e9 : viewer;
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ui-simulator-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.copyFileSync(path.join(__dirname, "ui-test-simulator.js"), path.join(root, "ui-test-simulator.js"));
  fs.copyFileSync(path.join(__dirname, "sim-pool.sh"), path.join(root, "sim-pool.sh"));
  fs.mkdirSync(path.join(root, "lib"));
  for (const lib of ["m4-simulator.js", "m4-simulator.sh"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(root, "lib", lib));
  // Every case runs as another Mac than the M4 unless it sets FAKE_LOCAL_HOSTNAME.
  fs.writeFileSync(path.join(root, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo "${FAKE_LOCAL_HOSTNAME:-Test-Mac}"\n', { mode: 0o755 });
  fs.writeFileSync(path.join(root, "sim-guard.sh"), "#!/bin/bash\nMAX_BOOTED=2\nexit 0\n");
  fs.writeFileSync(path.join(root, "open-simulator-gui.sh"), "#!/bin/bash\nprintf '%s\\n' \"$*\" >> \"$UI_GUI_LOG\"\nexit 0\n");
  fs.writeFileSync(path.join(root, "devices.json"), JSON.stringify({ devices: { runtime: devices } }));
  fs.writeFileSync(path.join(root, "xcrun"), `#!/bin/bash
case "$1" in
  simctl)
    printf '%s\\n' "$*" >> "$UI_SIMCTL_LOG"
    [ "$2" = boot ] && touch "$UI_REBOOTED"
    /bin/cat "$UI_DEVICES" ;;
  swift)
    printf '%s\\n' "$*" >> "$UI_SWIFT_LOG"
    ${viewer === "afterBoot" ? '[ -f "$UI_REBOOTED" ] && exit 0' : ""}
    n=$(( $(/bin/cat "$UI_SWIFT_COUNT" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$UI_SWIFT_COUNT"
    [ "$n" -gt ${failures} ] && exit 0; exit 1 ;;
  *) exit 99 ;;
esac
`, { mode: 0o755 });
  const run = (...args) => spawnSync(process.execPath, [path.join(root, "ui-test-simulator.js"), ...args], {
    encoding: "utf8",
    env: { ...process.env, FAKE_LOCAL_HOSTNAME: run.host || "", PATH: `${root}:${process.env.PATH}`, UI_DEVICES: path.join(root, "devices.json"), UI_SWIFT_LOG: path.join(root, "swift.log"),
      UI_SWIFT_COUNT: path.join(root, "swift.count"), UI_GUI_LOG: path.join(root, "gui.log"), PARENTODO_VIEWER_POLL_MS: "10",
      UI_SIMCTL_LOG: path.join(root, "simctl.log"), UI_REBOOTED: path.join(root, "rebooted") },
  });
  run.root = root;
  return run;
}

test("select resolves the existing iPhone 12 and rejects a caller's different device", (t) => {
  const run = fixture(t);
  assert.equal(run("select").stdout.trim(), id);
  assert.equal(run("select", id).status, 0);
  assert.equal(run("select", duo).status, 2);
});

for (const devices of [
  [],
  [{ ...pro, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" }],
  [pro, { ...pro, udid: duo }],
  [pool],
]) {
  test(`select refuses missing, renamed-type, or ambiguous devices: ${JSON.stringify(devices)}`, (t) => {
    assert.equal(fixture(t, devices)("select").status, 2);
  });
}

test("prepare allows one other booted simulator", (t) => {
  const run = fixture(t, [pro, other(duo)]);
  assert.equal(run("prepare", id).status, 0);
});

test("prepare refuses when two other simulators are already booted", (t) => {
  const run = fixture(t, [pro, other(duo), other(third)]);
  assert.equal(run("prepare", id).status, 2);
});

test("select with no UDID stays deterministic with a pool simulator present", (t) => {
  const run = fixture(t, [pro, pool]);
  assert.equal(run("select").stdout.trim(), id);
});

test("a pool iPhone 12 simulator is valid when named by UDID", (t) => {
  const run = fixture(t, [pro, pool]);
  assert.equal(run("select", poolId).stdout.trim(), poolId);
  assert.equal(run("destination", `platform=iOS Simulator,id=${poolId}`).stdout.trim(), poolId);
  assert.equal(run("prepare", poolId).stdout.trim(), poolId);
});

test("prepare passes the target device name to the viewer check", (t) => {
  const run = fixture(t, [pro, pool]);
  assert.equal(run("prepare", poolId).status, 0);
  assert.match(fs.readFileSync(path.join(run.root, "swift.log"), "utf8"), /Pool iPhone 12 A\n$/);
});

test("a wrong-type or unknown UDID is refused", (t) => {
  const run = fixture(t, [pro, wrongType(duo)]);
  assert.equal(run("select", duo).status, 2);
  assert.equal(run("prepare", duo).status, 2);
  assert.equal(run("destination", `platform=iOS Simulator,id=${duo}`).status, 2);
  assert.equal(run("prepare", third).status, 2);
});

test("an iPhone Duo is accepted when named by UDID, and select with no UDID still picks the iPhone 12", (t) => {
  const run = fixture(t, [pro, other(duo)]);
  assert.equal(run("select", duo).stdout.trim(), duo);
  assert.equal(run("destination", `platform=iOS Simulator,id=${duo}`).stdout.trim(), duo);
  assert.equal(run("prepare", duo).stdout.trim(), duo);
  assert.equal(run("select").stdout.trim(), id);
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
  "platform=iOS Simulator,name=iPhone 12",
  `platform=iOS Simulator,id=${id},id=${duo}`,
]) {
  test(`destination refuses an unpinned or different target: ${destination}`, (t) => {
    assert.equal(fixture(t)("destination", destination).status, 2);
  });
}

test("destination accepts exactly the existing simulator UDID", (t) => {
  assert.equal(fixture(t)("destination", `platform=iOS Simulator,id=${id}`).status, 0);
});

test("prepare opens a window for the exact target UDID", (t) => {
  const run = fixture(t, [pro, pool]);
  assert.equal(run("prepare", poolId).status, 0);
  assert.equal(fs.readFileSync(path.join(run.root, "gui.log"), "utf8").trim(), poolId);
});

test("prepare waits for the target viewer to appear before passing", (t) => {
  const run = fixture(t, [pro, pool], 2);
  const result = run("prepare", poolId);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(run.root, "swift.count"), "utf8").trim(), "3");
  assert.doesNotMatch(fs.readFileSync(path.join(run.root, "simctl.log"), "utf8"), /^simctl (shutdown|boot) /m, "a window that appears is not rebooted");
});

test("prepare reboots a target that was booted before Simulator.app launched and so has no window", (t) => {
  const run = fixture(t, [pro, pool], "afterBoot");
  const result = run("prepare", poolId);
  assert.equal(result.status, 0, result.stderr);
  const simctl = fs.readFileSync(path.join(run.root, "simctl.log"), "utf8");
  assert.match(simctl, new RegExp(`^simctl shutdown ${poolId}\\n(.*\\n)*simctl boot ${poolId}$`, "m"));
  assert.doesNotMatch(simctl, new RegExp(`^simctl (shutdown|boot) ${id}`, "m"), "the other simulator is left alone");
  assert.deepEqual(fs.readFileSync(path.join(run.root, "gui.log"), "utf8").trim().split("\n"), [poolId, poolId]);
});

test("prepare still refuses when the target viewer never appears", (t) => {
  const run = fixture(t, [pro, pool], false);
  const result = run("prepare", poolId);
  assert.equal(result.status, 2);
  assert.ok(Number(fs.readFileSync(path.join(run.root, "swift.count"), "utf8")) > 1, "the viewer check is retried");
});

// Review M3: unit runs use the same device without the UI lock, so a reboot would kill another lane's xcodebuild.
// sim-pool.sh reads the real process table, so the UDID is this run's own: another run's fake xcodebuild is not this one.
test("prepare refuses instead of rebooting a windowless target that a live xcodebuild is using", async (t) => {
  const poolId = crypto.randomUUID().toUpperCase();
  const run = fixture(t, [pro, { ...pool, udid: poolId }], "afterBoot");
  const fake = path.join(run.root, "xcodebuild");
  // ps names a process by the file it was started from, so bash started as .../xcodebuild is an xcodebuild to ps; a script
  // named xcodebuild is not (its executable is bash), and sim-pool.sh counts executables only.
  fs.symlinkSync("/bin/bash", fake);
  const busy = require("node:child_process").spawn(fake, ["-c", "sleep 30; :", "test-without-building", "-destination", `platform=iOS Simulator,id=${poolId}`], { stdio: "ignore" });
  t.after(() => busy.kill("SIGKILL"));
  for (const end = Date.now() + 120000; !spawnSync("/bin/ps", ["-o", "comm=", "-p", String(busy.pid)], { encoding: "utf8" }).stdout.trim().endsWith("/xcodebuild"); ) {
    assert.ok(Date.now() < end, "the fake xcodebuild never started");
    await new Promise((resolve) => setTimeout(resolve, 50));
  }

  const result = run("prepare", poolId);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stderr, new RegExp(`xcodebuild.*${busy.pid}|${busy.pid}.*xcodebuild`));
  assert.doesNotMatch(fs.readFileSync(path.join(run.root, "simctl.log"), "utf8"), /^simctl (shutdown|boot) /m);
});

// local-build runs this before any suite, so it must only read: one check, no window opened, no boot.
test("viewer checks the target's window once without opening, booting, or retrying", (t) => {
  const run = fixture(t, [pro, other(duo)], false);
  const result = run("viewer", duo);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /no visible viewer for iPhone Duo/);
  assert.deepEqual(fs.readFileSync(path.join(run.root, "swift.log"), "utf8").trim().split("\n").map((line) => line.split(" ").pop()), ["Duo"]);
  assert.equal(fs.existsSync(path.join(run.root, "gui.log")), false, "no window was opened");
  assert.doesNotMatch(fs.readFileSync(path.join(run.root, "simctl.log"), "utf8"), /^simctl (shutdown|boot) /m);
});

test("viewer passes and prints the UDID when the target's window is visible", (t) => {
  const run = fixture(t, [pro, other(duo)], true);
  const result = run("viewer", duo);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.trim(), duo);
});

// Review should-fix 2: on the M4, select with no UDID picked the simulator named "iPhone 12", the incident the Duo rule cites.
test("on the M4, select picks the iPhone Duo with no UDID and refuses the iPhone 12 or a destination by name", (t) => {
  const duoId = "DDDDDDDD-0000-4000-8000-00000000D0D0";
  const run = fixture(t, [pro, other(duoId)]);
  run.host = "Jasons-MacBook-Air";
  const picked = run("select");
  assert.equal(picked.status, 0, picked.stderr);
  assert.equal(picked.stdout.trim(), duoId);
  const twelve = run("select", id);
  assert.equal(twelve.status, 2);
  assert.match(twelve.stderr, new RegExp(`\\[ui-tests\\]: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${id} is iPhone 12\\. Fix: set PARENTODO_SIMULATOR_ID=${duoId}`));
  const byName = run("destination", "platform=iOS Simulator,name=iPhone 12");
  assert.equal(byName.status, 2);
  assert.match(byName.stderr, new RegExp(`names a simulator by name, not by id\\. Fix: pass -destination 'platform=iOS Simulator,id=${duoId}' \\(the iPhone Duo\\)`));
  const prepare = run("prepare", id);
  assert.equal(prepare.status, 2);
  assert.match(prepare.stderr, new RegExp(`Fix: use ${duoId} \\(the iPhone Duo\\) as the UI test simulator, then run the same command again`));
  run.host = "Jasons-MacBook-Pro";
  assert.equal(run("select").stdout.trim(), id, "another Mac keeps the iPhone 12 default");
});
