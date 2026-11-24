const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const GUARD = path.join(__dirname, "sim-guard.sh");
const UDID_A = "AAAAAAAA-1111-2222-3333-444444444444";
const UDID_B = "BBBBBBBB-1111-2222-3333-444444444444";
const UDID_C = "CCCCCCCC-1111-2222-3333-444444444444";
const UDID_D = "DDDDDDDD-1111-2222-3333-444444444444";

const SIMCTL_SHIM = `#!/usr/bin/env node
const fs = require("node:fs");
const [cmd, ...args] = process.argv.slice(2);
const devices = process.env.SIM_GUARD_TEST_DEVICES;
fs.appendFileSync(process.env.SIM_GUARD_TEST_LOG, "simctl " + [cmd, ...args].join(" ") + "\\n");
function setState(target, state) {
  const rows = fs.readFileSync(devices, "utf8").split("\\n").map((line) => {
    if (!line.includes("(Booted)") && !line.includes("(Shutdown)")) return line;
    if (!line.includes(\`(\${target})\`) && !line.includes(\`    \${target} (\`)) return line;
    return line.replace(/\\((Booted|Shutdown)\\)/, "(" + state + ")");
  });
  fs.writeFileSync(devices, rows.join("\\n"));
}
if (cmd === "list") {
  process.stdout.write(fs.readFileSync(devices, "utf8"));
  process.exit(0);
}
if (cmd === "boot" && process.env.SIM_GUARD_TEST_BOOT_FAIL_IF_BOOTED === "1") {
  const line = fs.readFileSync(devices, "utf8").split("\\n").find((row) => row.includes("(" + args[0] + ")"));
  if (line && line.includes("(Booted)")) {
    process.stderr.write("Unable to boot device in current state: Booted\\n");
    process.exit(149);
  }
}
if (cmd === "boot" || cmd === "shutdown") {
  setState(args[0], cmd === "boot" ? "Booted" : "Shutdown");
  process.exit(0);
}
if (cmd === "io") {
  fs.writeFileSync(args[args.length - 1], "captured");
  process.exit(0);
}
process.exit(1);
`;

const XCRUN_SHIM = `#!/bin/bash
[ "\${1:-}" = simctl ] || exit 1
shift
exec "$(dirname "$0")/simctl" "$@"
`;

// The guard reads the clock only through `date +%s`; this pins it so ages do not depend on machine load.
const DATE_SHIM = `#!/bin/bash
if [ "$#" = 1 ] && [ "$1" = +%s ] && [ -n "\${SIM_GUARD_TEST_NOW:-}" ]; then echo "$SIM_GUARD_TEST_NOW"; exit 0; fi
PATH="\${PATH#*:}" exec date "$@"
`;

const PGREP_SHIM = `#!/bin/bash
if [ "\${SIM_GUARD_TEST_BUILD:-0}" = "1" ]; then printf '%s\\n' '999 xcodebuild'; exit 0; fi
exit 1
`;

function makeFixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sim-guard-test-"));
  const bin = path.join(root, "bin");
  const tmp = path.join(root, "tmp");
  const slotState = path.join(root, "slots");
  fs.mkdirSync(bin, { recursive: true });
  fs.mkdirSync(tmp, { recursive: true });
  fs.mkdirSync(slotState, { recursive: true });
  // scutil: every case runs as another Mac than the M4, whose Duo-only guard lib/m4-simulator.sh tests on its own.
  const scutil = '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo Test-Mac\n';
  for (const [name, body] of [["simctl", SIMCTL_SHIM], ["xcrun", XCRUN_SHIM], ["pgrep", PGREP_SHIM], ["date", DATE_SHIM], ["scutil", scutil]]) {
    fs.writeFileSync(path.join(bin, name), body, { mode: 0o755 });
  }
  const fixture = {
    root,
    bin,
    tmp,
    slotState,
    devices: path.join(root, "devices.txt"),
    log: path.join(root, "simctl.log"),
    now: Math.floor(Date.now() / 1000),
  };
  fs.writeFileSync(fixture.log, "");
  fixture.setDevices = (rows) => fs.writeFileSync(fixture.devices, rows.join("\n") + "\n");
  fixture.setDevices([`    iPhone 17 Pro (${UDID_A}) (Shutdown) `, `    iPhone Duo (${UDID_B}) (Shutdown) `]);
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return fixture;
}

function run(fixture, args, env = {}) {
  return spawnSync("bash", [GUARD, ...args], {
    encoding: "utf8",
    env: {
      ...process.env,
      TMPDIR: fixture.tmp,
      PATH: `${fixture.bin}${path.delimiter}${process.env.PATH}`,
      PARENTODO_BUILD_SLOT_STATE_DIR: fixture.slotState,
      SIM_GUARD_TEST_DEVICES: fixture.devices,
      SIM_GUARD_TEST_LOG: fixture.log,
      SIM_GUARD_TEST_NOW: String(fixture.now),
      ...env,
    },
  });
}

function processStart(pid) {
  return spawnSync("ps", ["-o", "lstart=", "-p", String(pid)], { encoding: "utf8" }).stdout.trim();
}

function boot(fixture, udid, { ageSeconds = 300, ownerPid = process.pid, ownerStart } = {}) {
  const lines = fs.readFileSync(fixture.devices, "utf8").replace(`(${udid}) (Shutdown)`, `(${udid}) (Booted)`);
  fs.writeFileSync(fixture.devices, lines);
  if (ageSeconds === null) return;
  const dir = path.join(fixture.tmp, "parentodo-sim-guard", "boots");
  fs.mkdirSync(dir, { recursive: true });
  const start = ownerStart === undefined ? processStart(process.pid) : ownerStart;
  fs.writeFileSync(
    path.join(dir, `${udid}.stamp`),
    `booted_at=${fixture.now - ageSeconds}\nowner_pid=${ownerPid}\nowner_start=${start}\n`,
  );
}

test("usage errors exit 2", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, []).status, 2);
  assert.equal(run(fixture, ["teleport"]).status, 2);
  assert.equal(run(fixture, ["capture", UDID_A]).status, 2);
});

test("boot refuses exit 4 when three simulators are already booted", (t) => {
  const fixture = makeFixture(t);
  fixture.setDevices([UDID_A, UDID_B, UDID_C, UDID_D].map((u) => `    iPhone 17 Pro (${u}) (Shutdown) `));
  boot(fixture, UDID_A);
  boot(fixture, UDID_B);
  boot(fixture, UDID_C);
  const result = run(fixture, ["boot", UDID_D]);
  assert.equal(result.status, 4);
  assert.match(result.stderr, /already booted/);
  assert.doesNotMatch(fs.readFileSync(fixture.log, "utf8"), new RegExp(`simctl boot ${UDID_D}`));
});

test("boot allows a third simulator when two are booted", (t) => {
  const fixture = makeFixture(t);
  fixture.setDevices([UDID_A, UDID_B, UDID_C, UDID_D].map((u) => `    iPhone 17 Pro (${u}) (Shutdown) `));
  boot(fixture, UDID_A);
  boot(fixture, UDID_B);
  const result = run(fixture, ["boot", UDID_C]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(fs.readFileSync(fixture.log, "utf8"), new RegExp(`simctl boot ${UDID_C}`));
});

test("boot stamps the device and exits 0", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  const result = run(fixture, ["boot", "iPhone Duo"]);
  assert.equal(result.status, 0);
  const stamp = fs.readFileSync(path.join(fixture.tmp, "parentodo-sim-guard", "boots", `${UDID_B}.stamp`), "utf8");
  assert.match(stamp, /^booted_at=\d+$/m);
  assert.match(stamp, /^owner_pid=\d+$/m);
  assert.match(stamp, /^owner_start=\S/m);
});

test("boot through a guard on an already booted device stamps it and exits 0", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ageSeconds: null });
  const result = run(fixture, ["boot", UDID_A], { SIM_GUARD_TEST_BOOT_FAIL_IF_BOOTED: "1" });
  assert.equal(result.status, 0, result.stderr);
  const stamp = fs.readFileSync(path.join(fixture.tmp, "parentodo-sim-guard", "boots", `${UDID_A}.stamp`), "utf8");
  assert.match(stamp, /^booted_at=\d+$/m);
  assert.doesNotMatch(fs.readFileSync(fixture.log, "utf8"), /simctl boot /);
});

test("local-build boots the simulator through the guard", () => {
  const localBuild = fs.readFileSync(path.join(__dirname, "local-build.sh"), "utf8");
  assert.match(localBuild, /sim-guard\.sh"? boot/);
  assert.doesNotMatch(localBuild, /^\s*xcrun simctl boot/m);
});

test("capture refuses exit 5 inside the 90s icon-cache window", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ageSeconds: 30 });
  const stamp = fs.readFileSync(path.join(fixture.tmp, "parentodo-sim-guard", "boots", `${UDID_A}.stamp`), "utf8");
  const bootedAt = Number(/^booted_at=(\d+)$/m.exec(stamp)[1]);
  const result = run(fixture, ["capture", UDID_A, path.join(fixture.root, "shot.png")]);
  // The guard reads the clock while it runs. On a loaded Intel Mac a run took 4-8 s (opti, imac joint runs),
  // so the age is bounded by the clock around the run, not by a fixed 30-31 s.
  const latest = Math.floor(Date.now() / 1000) - bootedAt;
  assert.equal(result.status, 5);
  const age = Number((/booted (\d+)s ago; wait (\d+)s/.exec(result.stderr) || [])[1]);
  assert.ok(age >= 30 && age <= latest, `age ${age} is outside 30..${latest}: ${result.stderr}`);
  assert.match(result.stderr, new RegExp(`booted ${age}s ago; wait ${90 - age}s for the icon-cache storm to end`));
});

test("capture refuses exit 6 while a build is alive", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  const result = run(fixture, ["capture", UDID_A, path.join(fixture.root, "shot.png")], { SIM_GUARD_TEST_BUILD: "1" });
  assert.equal(result.status, 6);
  assert.match(result.stderr, /build is running/);
});

test("capture refuses exit 7 for a device that is not booted", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["capture", UDID_A, path.join(fixture.root, "shot.png")]);
  assert.equal(result.status, 7);
});

test("capture writes a screenshot on the happy path", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  const out = path.join(fixture.root, "shot.png");
  const result = run(fixture, ["capture", UDID_A, out]);
  assert.equal(result.status, 0);
  assert.equal(fs.readFileSync(out, "utf8"), "captured");
});

test("record points UI sessions at record-proof.sh instead of recording", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  const out = path.join(fixture.root, "clip.mp4");
  const result = run(fixture, ["record", UDID_A, out, "--fps", "15", "--scale", "0.5"]);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stderr, /scripts\/dev\/record-proof\.sh/);
  assert.doesNotMatch(fs.readFileSync(fixture.log, "utf8"), /recordVideo/);
  assert.equal(fs.existsSync(out), false);
});

test("status reports booted count, age, stamp and holder", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  boot(fixture, UDID_B, { ageSeconds: null });
  fs.mkdirSync(path.join(fixture.slotState, "slot-1"), { recursive: true });
  fs.writeFileSync(path.join(fixture.slotState, "slot-1", "simulator"), `${UDID_A}\n`);
  const result = run(fixture, ["status"]);
  assert.equal(result.status, 0);
  assert.match(result.stdout, /^booted=2$/m);
  assert.match(result.stdout, /^max_booted=3$/m);
  assert.match(result.stdout, new RegExp(`device=${UDID_A} .*age=300 stamp=yes held=slot-1`));
  assert.match(result.stdout, new RegExp(`device=${UDID_B} .*stamp=no held=-`));
});

test("shutdown --stale shuts down an unowned device and keeps an owned one", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ageSeconds: null });
  boot(fixture, UDID_B);
  const result = run(fixture, ["shutdown", "--stale"]);
  assert.equal(result.status, 0);
  const devices = fs.readFileSync(fixture.devices, "utf8");
  assert.match(devices, new RegExp(`\\(${UDID_A}\\) \\(Shutdown\\)`));
  assert.match(devices, new RegExp(`\\(${UDID_B}\\) \\(Booted\\)`));
});

test("shutdown --stale keeps a device a live build slot holds", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ageSeconds: null });
  fs.mkdirSync(path.join(fixture.slotState, "slot-1"), { recursive: true });
  fs.writeFileSync(path.join(fixture.slotState, "slot-1", "simulator"), `${UDID_A}\n`);
  const result = run(fixture, ["shutdown", "--stale"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(fs.readFileSync(fixture.devices, "utf8"), new RegExp(`\\(${UDID_A}\\) \\(Booted\\)`));
  assert.doesNotMatch(fs.readFileSync(fixture.log, "utf8"), new RegExp(`shutdown ${UDID_A}`));
});

test("shutdown --stale keeps a device whose stamp owner is still alive", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  const result = run(fixture, ["shutdown", "--stale"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(fs.readFileSync(fixture.devices, "utf8"), new RegExp(`\\(${UDID_A}\\) \\(Booted\\)`));
});

test("shutdown --stale treats a recycled owner pid as stale", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ownerStart: "Wed Jan  1 00:00:00 2020" });
  const result = run(fixture, ["shutdown", "--stale"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(fs.readFileSync(fixture.devices, "utf8"), new RegExp(`\\(${UDID_A}\\) \\(Shutdown\\)`));
});

test("shutdown --stale refuses exit 6 while a build is alive", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ageSeconds: null });
  const result = run(fixture, ["shutdown", "--stale"], { SIM_GUARD_TEST_BUILD: "1" });
  assert.equal(result.status, 6);
  assert.match(result.stderr, /build is running/);
  assert.match(fs.readFileSync(fixture.devices, "utf8"), new RegExp("\\(" + UDID_A + "\\) \\(Booted\\)"));
});

test("boot does not overwrite a live owner's stamp", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A, { ageSeconds: 30 });
  const stampPath = path.join(fixture.tmp, "parentodo-sim-guard", "boots", UDID_A + ".stamp");
  const before = fs.readFileSync(stampPath, "utf8");
  const result = run(fixture, ["boot", UDID_A]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(stampPath, "utf8"), before);
});

test("shutdown refuses exit 7 for a device that is not booted", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["shutdown", UDID_A]);
  assert.equal(result.status, 7);
});

// Review round 2, blocker 1: owner_start was ps lstart in the writer's locale and zone, so a sweep from a shell with another
// LANG or TZ read a live owner as recycled and shut down a simulator a build was using. Real boots on both sides.
const KOREAN = { LANG: "ko_KR.UTF-8", LC_ALL: "ko_KR.UTF-8", TZ: "Asia/Seoul" };
const ENGLISH = { LANG: "en_US.UTF-8", LC_ALL: "en_US.UTF-8", TZ: "UTC" };
for (const [name, bootEnv, sweepEnv] of [["Korean boot, English sweep", KOREAN, ENGLISH], ["English boot, Korean sweep", ENGLISH, KOREAN]]) {
  test(`shutdown --stale keeps a device whose live owner booted it in another locale and time zone (${name})`, (t) => {
    const fixture = makeFixture(t);
    const raw = (env) => spawnSync("/bin/ps", ["-o", "lstart=", "-p", String(process.pid)], { encoding: "utf8", env: { ...process.env, ...env } }).stdout.trim();
    assert.notEqual(raw(bootEnv), raw(sweepEnv), "the two locales print the same start time, so this case proves nothing");
    const booted = run(fixture, ["boot", UDID_A], bootEnv);
    assert.equal(booted.status, 0, booted.stderr);
    const stamp = fs.readFileSync(path.join(fixture.tmp, "parentodo-sim-guard", "boots", `${UDID_A}.stamp`), "utf8");
    assert.match(stamp, new RegExp(`^owner_pid=${process.pid}$`, "m"));
    const result = run(fixture, ["shutdown", "--stale"], sweepEnv);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, new RegExp(`keep ${UDID_A}: stamp owner is alive`));
    assert.match(fs.readFileSync(fixture.devices, "utf8"), new RegExp(`\\(${UDID_A}\\) \\(Booted\\)`));
  });
}

test("shutdown --stale keeps a device whose live owner's start time ps cannot read", (t) => {
  const fixture = makeFixture(t);
  boot(fixture, UDID_A);
  fs.writeFileSync(path.join(fixture.bin, "ps"), '#!/bin/bash\ncase "$*" in *lstart=*) exit 1;; esac\nexec /bin/ps "$@"\n', { mode: 0o755 });
  const result = run(fixture, ["shutdown", "--stale"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(fs.readFileSync(fixture.devices, "utf8"), new RegExp(`\\(${UDID_A}\\) \\(Booted\\)`));
});
