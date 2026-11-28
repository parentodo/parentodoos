const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("./lib/test-env");
const { execFileSync, spawn, spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const { once } = require("node:events");
const test = require("node:test");

const scriptPath = path.join(__dirname, "build-slot.sh");
const UDID = "11111111-2222-3333-4444-555555555555";
const OTHER_UDID = "66666666-7777-8888-9999-000000000000";

const SIMCTL_JSON = {
  devices: {
    "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
      { udid: "aaaaaaaa-1111-1111-1111-111111111111", isAvailable: true, state: "Booted", name: "iPhone 16",
        deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16" },
      { udid: UDID, isAvailable: true, state: "Shutdown", name: "iPhone 15",
        deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-15" },
      { udid: OTHER_UDID, isAvailable: true, state: "Shutdown", name: "iPhone SE",
        deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-SE" },
      { udid: "bbbbbbbb-1111-1111-1111-111111111111", isAvailable: true, state: "Shutdown", name: "iPad Pro",
        deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPad-Pro" },
    ],
  },
};

// macOS checks every newly written executable the first time it runs and remembers the answer for that file: 0.3 to 4 s
// a file on the Intel imac under load, under 10 ms for a later run of the same file or of a symlink to it. Every case
// used to write its own ps, xcrun, scutil and lsof stubs and run them, so the file outran the preflight's 120 s
// per-file limit there. Each stub body is now one file named by its sha256 in a per-user folder kept across runs, and
// every fixture links to it: a Mac waits once per body, not once per case. The same scheme as scripts/setup.test.js.
// Execute nothing a case wrote with fs.writeFileSync; link it with linkBody, which also replaces a link in place.
let bodyDir;
function bodyFile(body) {
  if (!bodyDir) {
    bodyDir = path.join(os.tmpdir(), `parentodo-test-exec-bodies-${process.getuid()}`);
    fs.mkdirSync(bodyDir, { recursive: true, mode: 0o700 });
    const st = fs.lstatSync(bodyDir);
    // Another user's folder could hold other bodies under these names: use a folder of this run's own instead.
    if (!st.isDirectory() || st.uid !== process.getuid() || (st.mode & 0o022) !== 0) {
      bodyDir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-build-slot-bodies-"));
      const own = bodyDir;
      process.on("exit", () => fs.rmSync(own, { recursive: true, force: true }));
    }
    bodyDir = fs.realpathSync(bodyDir);
  }
  const file = path.join(bodyDir, crypto.createHash("sha256").update(body).digest("hex"));
  let same = false;
  try { same = fs.readFileSync(file, "utf8") === body && (fs.statSync(file).mode & 0o777) === 0o755; } catch {}
  if (!same) {
    // Write then rename, so a parallel run never executes a half-written file.
    const part = `${file}.${process.pid}.part`;
    fs.writeFileSync(part, body, { mode: 0o755 });
    fs.chmodSync(part, 0o755);
    fs.renameSync(part, file);
  }
  return file;
}
// An executable at dest whose body is body. A write through an existing link would change the shared body, so the
// old link goes first.
function linkBody(dest, body) {
  fs.rmSync(dest, { force: true });
  fs.symlinkSync(bodyFile(body), dest);
}

function derivedPath(fixture, slot) { return path.join(fixture.derivedRoot, `wt-${path.basename(fixture.repo)}-slot${slot}`); }

function makeFixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-build-slot-test-"));
  const repo = path.join(root, `repo-${path.basename(root)}`);
  const stateDir = path.join(root, "state");
  const binDir = path.join(root, "bin");
  const scripts = path.join(repo, "scripts", "build");
  fs.mkdirSync(scripts, { recursive: true });
  fs.mkdirSync(binDir, { recursive: true });
  fs.copyFileSync(scriptPath, path.join(scripts, "build-slot.sh"));
  fs.copyFileSync(path.join(__dirname, "build-paths.sh"), path.join(scripts, "build-paths.sh"));
  fs.copyFileSync(path.join(__dirname, "sim-pool.sh"), path.join(scripts, "sim-pool.sh"));
  const ports = path.join(__dirname, "..", "dev", "emulator-ports.sh");
  if (fs.existsSync(ports)) {
    fs.mkdirSync(path.join(repo, "scripts", "dev"), { recursive: true });
    fs.copyFileSync(ports, path.join(repo, "scripts", "dev", "emulator-ports.sh"));
  }
  fs.copyFileSync(path.join(__dirname, "sim-guard.sh"), path.join(scripts, "sim-guard.sh"));
  const uiLock = path.join(__dirname, "lib", "ui-test-lock.sh");
  fs.mkdirSync(path.join(scripts, "lib"), { recursive: true });
  fs.copyFileSync(uiLock, path.join(scripts, "lib", "ui-test-lock.sh"));
  for (const lib of ["m4-simulator.sh", "m4-simulator.js", "proc-start.sh", "xcode-project.sh"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(scripts, "lib", lib));
  fs.mkdirSync(path.join(root, "tmp"), { recursive: true });
  execFileSync("git", ["init", "-q", repo], { stdio: "ignore" });
  const volume = path.join(root, "build-volume"); fs.mkdirSync(volume, { recursive: true });
  const simctl = path.join(root, "simctl.json");
  fs.writeFileSync(simctl, JSON.stringify(SIMCTL_JSON));

  linkBody(path.join(binDir, "lsof"), "#!/bin/bash\nexit 1\n");
  // The M4 is recognised by its LocalHostName; every case runs as another Mac unless it sets FAKE_LOCAL_HOSTNAME.
  linkBody(path.join(binDir, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo "${FAKE_LOCAL_HOSTNAME:-Test-Mac}"\n');
  linkBody(path.join(binDir, "ps"), [
    "#!/bin/bash",
    // FAKE_PS_REAL=1 reads the real process table, for cases about real process trees.
    // FAKE_PS_LSTART_FAIL=1: ps cannot read a start time, as when a fork fails under load.
    'if [ -n "${FAKE_PS_LSTART_FAIL:-}" ]; then case "$*" in *"lstart="*) exit 1;; esac; fi',
    '[ -z "${FAKE_PS_REAL:-}" ] || exec /bin/ps "$@"',
    'case "$*" in *"-o ppid="*|*"-o command="*|*"-o lstart="*|*"-o args="*) exec /bin/ps "$@";; esac',
    // FAKE_PS_OUTPUT lines are "pid command...": the executable table names the first word of the command as comm.
    'case "$*" in *"comm="*) [ -z "${FAKE_PS_OUTPUT:-}" ] || printf "%s\\n" "$FAKE_PS_OUTPUT" | awk \'{ print $1, 1, $2 }\'; exit 0;; esac',
    'if [ -n "${FAKE_PS_OUTPUT:-}" ]; then printf "%s\\n" "$FAKE_PS_OUTPUT"; fi',
    "exit 0", "",
  ].join("\n"));
  linkBody(path.join(binDir, "xcrun"), [
    "#!/bin/bash",
    'if [ "$1" = simctl ]; then',
    '  case "$2" in',
    "    list)",
    // FAKE_SIMCTL_HANG_MARK: the listing never returns, so an acquire that lists simulators keeps holding the lock.
    '      if [ -n "${FAKE_SIMCTL_HANG_MARK:-}" ]; then : > "$FAKE_SIMCTL_HANG_MARK"; sleep 60; fi',
    '      if [ -n "${FAKE_SIMCTL_JSON:-}" ] && [[ " $* " == *" --json "* ]]; then cat "$FAKE_SIMCTL_JSON"; exit 0; fi',
    '      for udid in ${FAKE_SIMCTL_BOOTED:-}; do printf "    iPhone (Fake) (%s) (Booted) \\n" "$udid"; done',
    "      exit 0",
    "      ;;\n    shutdown)",
    '      [ -z "${FAKE_SIMCTL_LOG:-}" ] || printf "%s\\n" "$3" >> "$FAKE_SIMCTL_LOG"',
    '      [ "${FAKE_SIMCTL_SHUTDOWN_RC:-0}" = 0 ] || exit "$FAKE_SIMCTL_SHUTDOWN_RC"',
    "      exit 0",
    "      ;;\n    boot|bootstatus|spawn) exit 0 ;;",
    "  esac",
    "fi",
    "exit 1",
  ].join("\n") + "\n");

  const groups = [];
  // adopt(pid): pid leads its own process group (spawned detached), which the cleanup below stops.
  const fixture = { root, repo, stateDir, binDir, simctl, volume, derivedRoot: path.join(volume, "DerivedData"), script: path.join(scripts, "build-slot.sh"),
    adopt: (pid) => { groups.push(pid); } };
  // node:test runs after hooks in the order they were added, so this one runs before any hook the test adds itself. A
  // process still writing into root (a waiter's poll) made rmSync fail with ENOTEMPTY, so every group is dead first.
  t.after(async () => {
    await Promise.all(groups.map(stopGroup));
    for (let slot = 1; slot <= 4; slot += 1) fs.rmSync(derivedPath(fixture, slot), { recursive: true, force: true });
    fs.rmSync(root, { recursive: true, force: true });
  });
  return fixture;
}

// Members are read from ps and killed one pid at a time: on macOS a SIGKILL to the group (kill(-pgid)) left a lane's
// `sleep 300` running after its leader died, and kill(-pgid, 0) answers EPERM rather than ESRCH for a group of zombies.
function groupMembers(pgid) {
  return execFileSync("/bin/ps", ["-axo", "pid=,pgid=,stat="], { encoding: "utf8" }).split("\n").map((line) => line.trim().split(/\s+/))
    .filter(([, group, stat]) => group === String(pgid) && !stat.startsWith("Z")).map(([pid]) => Number(pid));
}

async function stopGroup(pgid) {
  await until(() => {
    const members = groupMembers(pgid);
    for (const pid of members) { try { process.kill(pid, "SIGKILL"); } catch (error) { if (error.code !== "ESRCH") throw error; } }
    return members.length === 0;
  }, `process group ${pgid} to exit after SIGKILL`);
}

function envFor(fixture, extra = {}) {
  const base = sealedEnv({ PATH: `${fixture.binDir}:${process.env.PATH}`, PARENTODO_BUILD_SLOT_STATE_DIR: fixture.stateDir,
    PARENTODO_BUILD_VOLUME_ROOT: fixture.volume, PARENTODO_BUILD_SLOTS: "",
    // The fixture's DerivedData sits on this Mac's TMPDIR disk; only the disk guard case may depend on its free space.
    PARENTODO_BUILD_SLOT_MIN_FREE_GB: "0", FAKE_PS_OUTPUT: "", FAKE_SIMCTL_JSON: "", FAKE_SIMCTL_BOOTED: "", FAKE_SIMCTL_LOG: "", FAKE_SIMCTL_SHUTDOWN_RC: "",
    PARENTODO_SIMULATOR_ID: "", FAKE_LOCAL_HOSTNAME: "", BUILD_SLOT_WAIT_SECONDS: "", BUILD_SLOT_WAIT_POLL_SECONDS: "", FAKE_PS_REAL: "", FAKE_PS_LSTART_FAIL: "", FAKE_SIMCTL_HANG_MARK: "",
    // The lock is held for well under a second; a limit no load can reach keeps a slow Mac from failing a case (the imac
    // gate once hit 30 s). The case that proves a stuck holder is still reported sets its own limit.
    BUILD_SLOT_LOCK_TIMEOUT_SECONDS: "300", XCODEBUILD_DERIVED_DATA_PATH: "", PARENTODO_EMULATOR_PORT_OFFSET: "",
    // UI-run queue state stays inside the fixture: this Mac's real UI runs must never be counted.
    TMPDIR: path.join(fixture.root, "tmp"), PARENTODO_CONFIG_DIR: path.join(fixture.root, "config"),
    PARENTODO_UI_TEST_MAX_CONCURRENT: "", PARENTODO_UI_TEST_WAIT_SECONDS: "300", PARENTODO_UI_TEST_WAIT_POLL_SECONDS: "0.2" });
  return { ...base, ...extra };
}

function run(fixture, args, extraEnv = {}) {
  return spawnSync("bash", [fixture.script, ...args], { encoding: "utf8", env: envFor(fixture, extraEnv) });
}

function slotStates(fixture) {
  const result = run(fixture, ["status", "--json"]);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout).slots;
}

function shq(value) { return `'${value.replace(/'/g, "'\\''")}'`; }

function startLane(fixture, holdSeconds, extraEnv = {}) {
  const script = shq(fixture.script);
  const command = [
    `eval "$(${script} acquire)"`,
    `if [ -z "\${BUILD_SLOT:-}" ]; then echo 'lane acquire failed' >&2; exit 1; fi`,
    `printf 'BUILD_SLOT=%s\\n' "$BUILD_SLOT"`,
    `printf 'PARENTODO_EMULATOR_PORT_OFFSET=%s\\n' "$PARENTODO_EMULATOR_PORT_OFFSET"`,
    `printf 'XCODEBUILD_DERIVED_DATA_PATH=%s\\n' "$XCODEBUILD_DERIVED_DATA_PATH"`,
    `printf 'READY\\n' >&2`,
    `sleep ${holdSeconds}`,
  ].join("; ");
  const child = spawn("bash", ["-c", command], {
    env: envFor(fixture, extraEnv),
    stdio: ["ignore", "pipe", "pipe"],
    detached: true,
  });
  fixture.adopt(child.pid);
  // Recorded at spawn: a lane that exits while the test still awaits another lane's READY would
  // otherwise fire "exit" before a later once() listens, and the test would wait forever.
  const exited = once(child, "exit");
  let stdout = "";
  let stderr = "";
  let markReady;
  const ready = new Promise((resolve, reject) => {
    markReady = resolve;
    child.on("exit", (code) => {
      if (!stderr.includes("READY\n")) reject(new Error(`lane exited ${code} before READY: ${stderr}`));
    });
  });
  child.stdout.on("data", (chunk) => { stdout += chunk.toString(); });
  child.stderr.on("data", (chunk) => { stderr += chunk.toString(); if (stderr.includes("READY\n")) markReady(); });
  return { child, ready, exited, stdout: () => stdout, stderr: () => stderr };
}

function stopLane(lane, signal = "SIGKILL") {
  try { process.kill(-lane.child.pid, signal); } catch (error) { if (error.code !== "ESRCH") throw error; }
}

function parseAssignments(stdout) {
  const values = {};
  for (const line of stdout.trim().split("\n")) { const match = /^([A-Z_]+)=(.*)$/.exec(line); assert.ok(match, `unexpected stdout line: ${line}`); values[match[1]] = match[2]; }
  return values;
}

function readField(fixture, slot, field) {
  return fs.readFileSync(path.join(fixture.stateDir, `slot-${slot}`, field), "utf8").trim();
}

function writeSlot(fixture, slot, fields) {
  const dir = path.join(fixture.stateDir, `slot-${slot}`);
  fs.mkdirSync(dir, { recursive: true });
  for (const [field, value] of Object.entries(fields)) fs.writeFileSync(path.join(dir, field), `${value}\n`);
}

function assertAlivePid(pid) {
  assert.match(String(pid), /^[0-9]+$/, `owner is not a pid: ${pid}`);
  assert.doesNotThrow(() => process.kill(Number(pid), 0), `owner pid ${pid} is not alive`);
}

function deadPid() { const result = spawnSync("true", [], { stdio: "ignore" }); assert.ok(result.pid > 0, "could not spawn a throwaway process"); return result.pid; }

test("acquire prints the four assignments and creates slot 1", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(
    result.stdout,
    [
      "BUILD_SLOT=1",
      "PARENTODO_EMULATOR_PORT_OFFSET=10",
      `PARENTODO_SIMULATOR_ID=${UDID}`,
      `XCODEBUILD_DERIVED_DATA_PATH=${derivedPath(fixture, 1)}`,
    ].join("\n") + "\n",
  );

  assert.equal(readField(fixture, 1, "offset"), "10");
  assert.equal(readField(fixture, 1, "simulator"), UDID);
  assert.equal(readField(fixture, 1, "derived_data"), derivedPath(fixture, 1));
  assert.equal(readField(fixture, 1, "repo"), fs.realpathSync(fixture.repo));
  assert.match(readField(fixture, 1, "acquired_at"), /^[0-9]+$/);
  assertAlivePid(readField(fixture, 1, "owner"));
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "lock")), false, "lock was not released");
});

test("a second acquire takes slot 2 with another offset and derived data path", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);

  const second = run(fixture, ["acquire", "--simulator", OTHER_UDID]);
  assert.equal(second.status, 0, second.stderr);
  const values = parseAssignments(second.stdout);
  assert.equal(values.BUILD_SLOT, "2");
  assert.equal(values.PARENTODO_EMULATOR_PORT_OFFSET, "20");
  assert.equal(values.XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 2));
  assert.notEqual(values.XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 1));
  assert.equal(readField(fixture, 2, "offset"), "20");
  assert.equal(readField(fixture, 2, "simulator"), OTHER_UDID);
});

// Lead measurement 2026-11-24: a lane that got slot 2 after building in slot 1 rebuilt cold (~12 min under load vs ~2 min
// warm), because the DerivedData path followed the slot number.
test("a lease keeps its worktree's warm DerivedData when another repo holds slot 1", (t) => {
  const fixture = makeFixture(t);
  writeSlot(fixture, 1, { owner: process.pid, offset: 10, simulator: OTHER_UDID, repo: "/elsewhere/other-repo",
    derived_data: path.join(fixture.derivedRoot, "wt-other-repo-slot1"), acquired_at: 1 });
  fs.mkdirSync(derivedPath(fixture, 1), { recursive: true });
  const result = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  const values = parseAssignments(result.stdout);
  assert.equal(values.BUILD_SLOT, "2");
  assert.equal(values.XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 1));
});

test("a lease takes a warm DerivedData path over a lower one that is not on disk", (t) => {
  const fixture = makeFixture(t);
  fs.mkdirSync(derivedPath(fixture, 2), { recursive: true });
  const result = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  const values = parseAssignments(result.stdout);
  assert.equal(values.BUILD_SLOT, "1");
  assert.equal(values.XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 2));
});

test("two live leases of one worktree never share a DerivedData path, even a warm one", (t) => {
  const fixture = makeFixture(t);
  fs.mkdirSync(derivedPath(fixture, 1), { recursive: true });
  const first = run(fixture, ["acquire", "--slots", "3", "--simulator", UDID]);
  const second = run(fixture, ["acquire", "--slots", "3", "--simulator", OTHER_UDID]);
  assert.equal(first.status, 0, first.stderr);
  assert.equal(second.status, 0, second.stderr);
  assert.equal(parseAssignments(first.stdout).XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 1));
  assert.equal(parseAssignments(second.stdout).XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 2));
});

test("a dead lease's DerivedData path is free again", (t) => {
  const fixture = makeFixture(t);
  writeSlot(fixture, 1, { owner: deadPid(), offset: 10, simulator: OTHER_UDID, repo: fixture.repo, derived_data: derivedPath(fixture, 1), acquired_at: 1 });
  fs.mkdirSync(derivedPath(fixture, 1), { recursive: true });
  const result = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(parseAssignments(result.stdout).XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 1));
});

test("release deletes the DerivedData path its lease holds under another slot number, and only that one", (t) => {
  const fixture = makeFixture(t);
  for (const slot of [1, 2]) {
    fs.mkdirSync(derivedPath(fixture, slot), { recursive: true });
    fs.writeFileSync(path.join(derivedPath(fixture, slot), "build.db"), "x\n");
  }
  writeSlot(fixture, 2, { owner: process.pid, offset: 20, simulator: UDID, repo: fixture.repo, derived_data: derivedPath(fixture, 1), acquired_at: 1 });
  const kept = run(fixture, ["release", "--slot", "2", "--keep-derived-data"]);
  assert.equal(kept.status, 0, kept.stderr);
  assert.ok(fs.existsSync(derivedPath(fixture, 1)), "--keep-derived-data deleted the lease's path");
  writeSlot(fixture, 2, { owner: process.pid, offset: 20, simulator: UDID, repo: fixture.repo, derived_data: derivedPath(fixture, 1), acquired_at: 1 });
  const result = run(fixture, ["release", "--slot", "2"]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.existsSync(derivedPath(fixture, 1)), false, "the lease's own path survived a plain release");
  assert.ok(fs.existsSync(derivedPath(fixture, 2)), "release deleted a path its lease did not hold");
  assert.doesNotMatch(result.stderr, /not deleting/);
});

test("a third acquire at --slots 2 exits 2 and leaves both slots intact", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);
  assert.equal(run(fixture, ["acquire", "--simulator", OTHER_UDID]).status, 0);

  // A simulator no slot leases: one another slot leases is refused first, as "already leased".
  const third = run(fixture, ["acquire", "--slots", "2", "--simulator", "99999999-2222-3333-4444-555555555555"]);
  assert.equal(third.status, 2, third.stdout + third.stderr);
  assert.match(third.stderr, /no free build slot/);
  assert.equal(third.stdout, "");
  assert.ok(fs.existsSync(path.join(fixture.stateDir, "slot-1")));
  assert.ok(fs.existsSync(path.join(fixture.stateDir, "slot-2")));
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-3")), false);
});

test("acquire refuses a simulator another live slot already leases", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);

  const again = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(again.status, 2, again.stdout + again.stderr);
  assert.match(again.stderr, /already leased/);
  assert.equal(again.stdout, "");
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-2")), false);
});

test("acquire through command substitution leases to the calling shell", (t) => {
  const fixture = makeFixture(t);
  const command = `eval "$(${shq(fixture.script)} acquire)"; ${shq(fixture.script)} status --json`;
  const result = spawnSync("bash", ["-c", command], {
    encoding: "utf8",
    env: envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl }),
  });
  assert.equal(result.status, 0, result.stderr);
  const status = JSON.parse(result.stdout);
  assert.equal(status.slots[0].state, "leased");
  assert.equal(status.slots[0].offset, 10);
  assert.equal(status.slots[0].owner_parent, result.pid);
  assert.equal(readField(fixture, 1, "owner_parent"), String(result.pid));
  assert.notEqual(readField(fixture, 1, "owner"), String(result.pid));
});

test("a command-substitution lease survives its shell and frees after it exits", async (t) => {
  const fixture = makeFixture(t);
  const lane = startLane(fixture, 300, { FAKE_SIMCTL_JSON: fixture.simctl });
  await lane.ready;

  assert.equal(slotStates(fixture)[0].state, "leased");
  assert.equal(readField(fixture, 1, "owner_parent"), String(lane.child.pid));

  stopLane(lane, "SIGTERM");
  await lane.exited;

  const after = run(fixture, ["acquire", "--slots", "1", "--simulator", UDID]);
  assert.equal(after.status, 0, after.stdout + after.stderr);
  assert.equal(parseAssignments(after.stdout).BUILD_SLOT, "1");
});

test("two command-substitution lanes take different slots, offsets and derived data", async (t) => {
  const fixture = makeFixture(t);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl };
  // Both lanes hold until the test has read both leases: a lane that released early (it once held 2 s) let a
  // slow second lane reuse slot 1 on a loaded Mac.
  const lanes = [startLane(fixture, 300, env), startLane(fixture, 300, env)];
  await Promise.all(lanes.map((lane) => lane.ready));

  const leases = lanes
    .map((lane) => parseAssignments(lane.stdout()))
    .sort((left, right) => Number(left.BUILD_SLOT) - Number(right.BUILD_SLOT));
  assert.deepEqual(leases.map((lease) => lease.BUILD_SLOT), ["1", "2"]);
  assert.deepEqual(leases.map((lease) => lease.PARENTODO_EMULATOR_PORT_OFFSET), ["10", "20"]);
  assert.equal(leases[0].XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 1));
  assert.equal(leases[1].XCODEBUILD_DERIVED_DATA_PATH, derivedPath(fixture, 2));
  assert.notEqual(leases[0].XCODEBUILD_DERIVED_DATA_PATH, leases[1].XCODEBUILD_DERIVED_DATA_PATH);
});

test("a third command-substitution acquire exits 2 while two lanes hold", async (t) => {
  const fixture = makeFixture(t);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl };
  const lanes = [startLane(fixture, 300, env), startLane(fixture, 300, env)];
  await Promise.all(lanes.map((lane) => lane.ready));

  const third = run(fixture, ["acquire"], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(third.status, 2, third.stdout + third.stderr);
  assert.match(third.stderr, /no free build slot/);
  assert.equal(third.stdout, "");
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-3")), false);

  lanes.forEach((lane) => stopLane(lane, "SIGTERM"));
  await Promise.all(lanes.map((lane) => lane.exited));
});

test("acquire exits 2 when every emulator port set is listening", (t) => {
  const fixture = makeFixture(t);
  linkBody(path.join(fixture.binDir, "lsof"), '#!/bin/bash\nprintf "99\\n"\n');

  const result = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, /no free emulator port offset/);
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
});

test("a slot whose owner pid is dead is reclaimed", (t) => {
  const fixture = makeFixture(t);
  const stale = deadPid();
  writeSlot(fixture, 1, {
    owner: stale,
    repo: fs.realpathSync(fixture.repo),
    offset: 40,
    simulator: OTHER_UDID,
    derived_data: derivedPath(fixture, 1),
    acquired_at: 1,
  });

  const result = run(fixture, ["acquire", "--slots", "1", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  const values = parseAssignments(result.stdout);
  assert.equal(values.BUILD_SLOT, "1");
  assert.equal(values.PARENTODO_EMULATOR_PORT_OFFSET, "10");
  assertAlivePid(readField(fixture, 1, "owner"));
  assert.notEqual(readField(fixture, 1, "owner"), String(stale));
  assert.match(readField(fixture, 1, "acquired_at"), /^[0-9]+$/);
});

test("a partially written slot record is reported free and reclaimed by acquire", (t) => {
  const fixture = makeFixture(t);
  writeSlot(fixture, 1, { repo: fs.realpathSync(fixture.repo) });

  assert.equal(slotStates(fixture)[0].state, "free");

  const acquired = run(fixture, ["acquire", "--slots", "1", "--simulator", UDID]);
  assert.equal(acquired.status, 0, acquired.stdout + acquired.stderr);
  const values = parseAssignments(acquired.stdout);
  assert.equal(values.BUILD_SLOT, "1");
  assert.equal(values.PARENTODO_EMULATOR_PORT_OFFSET, "10");
  assertAlivePid(readField(fixture, 1, "owner"));
  assert.equal(readField(fixture, 1, "simulator"), UDID);
  assert.equal(readField(fixture, 1, "offset"), "10");
});

test("acquire leaves no temporary slot directory in the state dir", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["acquire", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  const leftovers = fs.readdirSync(fixture.stateDir).filter((name) => name.startsWith(".slot-"));
  assert.deepEqual(leftovers, []);
});

test("release removes the record and the derived data directory", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);
  const derived = derivedPath(fixture, 1);
  fs.mkdirSync(derived, { recursive: true });
  fs.writeFileSync(path.join(derived, "build.db"), Buffer.alloc(2 * 1024 * 1024));
  assert.ok(fs.existsSync(derived));

  const result = run(fixture, ["release"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /slot 1/);
  const megabytes = /(\d+) MB reclaimed/.exec(result.stdout);
  assert.ok(megabytes, `no reclaimed size in: ${result.stdout}`);
  assert.ok(Number(megabytes[1]) >= 1, `unexpected reclaimed size: ${result.stdout}`);
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
  assert.equal(fs.existsSync(derived), false);
});

test("acquire and release in one bash -c free the slot and its derived data", (t) => {
  const fixture = makeFixture(t);
  const command = [
    `eval "$(${shq(fixture.script)} acquire)"`,
    `mkdir -p "$XCODEBUILD_DERIVED_DATA_PATH"`,
    `head -c 4000000 /dev/zero > "$XCODEBUILD_DERIVED_DATA_PATH/build.db"`,
    `${shq(fixture.script)} release`,
    `printf 'RELEASE_RC=%s\\n' $?`,
  ].join("; ");
  const result = spawnSync("bash", ["-c", command], {
    encoding: "utf8",
    env: envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl }),
  });

  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /released slot 1/);
  const megabytes = /(\d+) MB reclaimed/.exec(result.stdout);
  assert.ok(megabytes, `no reclaimed size in: ${result.stdout}`);
  assert.ok(Number(megabytes[1]) >= 1, `unexpected reclaimed size: ${result.stdout}`);
  assert.match(result.stdout, /RELEASE_RC=0/);
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
  assert.equal(fs.existsSync(derivedPath(fixture, 1)), false);
});

test("release without --slot frees only the shell that acquired the slot", async (t) => {
  const fixture = makeFixture(t);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl };
  const first = startLane(fixture, 300, env);
  await first.ready;
  assert.equal(parseAssignments(first.stdout()).BUILD_SLOT, "1");

  const command = [
    `eval "$(${shq(fixture.script)} acquire)"`,
    `printf 'SECOND_SLOT=%s\\n' "$BUILD_SLOT"`,
    `mkdir -p "$XCODEBUILD_DERIVED_DATA_PATH"`,
    `printf 'x\\n' > "$XCODEBUILD_DERIVED_DATA_PATH/build.db"`,
    `${shq(fixture.script)} release`,
    `printf 'RELEASE_RC=%s\\n' $?`,
  ].join("; ");
  const second = spawnSync("bash", ["-c", command], { encoding: "utf8", env: envFor(fixture, env) });

  assert.equal(second.status, 0, second.stderr);
  assert.match(second.stdout, /SECOND_SLOT=2/);
  assert.match(second.stdout, /released slot 2/);
  assert.match(second.stdout, /RELEASE_RC=0/);
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-2")), false);
  assert.equal(fs.existsSync(derivedPath(fixture, 2)), false);
  assert.ok(fs.existsSync(path.join(fixture.stateDir, "slot-1")), "first slot record was removed");

  const slots = slotStates(fixture);
  assert.equal(slots[0].state, "leased");
  assert.equal(slots[1].state, "free");
});

test("release reports 0 MB for a derived data path outside the slot pattern", (t) => {
  const fixture = makeFixture(t);
  // Named per fixture: a fixed path was shared by every copy of this file running at once (two gates on one Mac).
  const unrelated = `/tmp/wt-unrelated-${path.basename(fixture.root)}-slot1`;
  fs.rmSync(unrelated, { recursive: true, force: true });
  t.after(() => fs.rmSync(unrelated, { recursive: true, force: true }));
  fs.mkdirSync(unrelated, { recursive: true });
  fs.writeFileSync(path.join(unrelated, "build.db"), Buffer.alloc(1024 * 1024));
  writeSlot(fixture, 1, {
    owner: process.pid,
    owner_parent: process.ppid,
    repo: fs.realpathSync(fixture.repo),
    offset: 10,
    simulator: UDID,
    derived_data: unrelated,
    acquired_at: Math.floor(Date.now() / 1000),
  });

  const result = run(fixture, ["release", "--slot", "1"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /released slot 1, 0 MB reclaimed/);
  assert.doesNotMatch(result.stdout, /1 MB reclaimed/);
  assert.ok(result.stderr.includes(`not deleting unverified derived data path: ${unrelated}\n`), result.stderr);
  assert.ok(fs.existsSync(unrelated), "unrelated derived data was deleted");
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
});

test("release --keep-derived-data keeps the derived data directory", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);
  const derived = derivedPath(fixture, 1);
  fs.mkdirSync(derived, { recursive: true });
  fs.writeFileSync(path.join(derived, "build.db"), "kept\n");

  const result = run(fixture, ["release", "--slot", "1", "--keep-derived-data"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /slot 1/);
  assert.match(result.stdout, /0 MB reclaimed/);
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
  assert.ok(fs.existsSync(derived), "derived data was deleted");
});

test("release refuses with exit 5 while a live xcodebuild uses the slot", (t) => {
  const fixture = makeFixture(t);
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);
  const derived = derivedPath(fixture, 1);
  fs.mkdirSync(derived, { recursive: true });

  const result = run(fixture, ["release", "--slot", "1"], {
    FAKE_PS_OUTPUT: `4242 xcodebuild -derivedDataPath ${derived} build`,
  });
  assert.equal(result.status, 5, result.stdout + result.stderr);
  assert.match(result.stderr, /live xcodebuild/);
  assert.ok(fs.existsSync(path.join(fixture.stateDir, "slot-1")), "record was removed");
  assert.ok(fs.existsSync(derived), "derived data was removed");
});

test("status --json reports the leased slot and the free ones", (t) => {
  const fixture = makeFixture(t);
  const acquired = parseAssignments(run(fixture, ["acquire", "--simulator", UDID]).stdout);

  const result = run(fixture, ["status", "--json"]);
  assert.equal(result.status, 0, result.stderr);
  const status = JSON.parse(result.stdout);
  assert.equal(status.max, 2);
  assert.equal(status.slots.length, 2);
  const [first, second] = status.slots;
  assert.equal(first.index, 1);
  assert.equal(first.state, "leased");
  assert.equal(first.offset, 10);
  assert.equal(first.simulator, UDID);
  assert.equal(first.derived_data, derivedPath(fixture, 1));
  assert.equal(first.repo, fs.realpathSync(fixture.repo));
  assert.equal(typeof first.pid, "number");
  assert.equal(typeof first.age_seconds, "number");
  assert.equal(second.index, 2);
  assert.equal(second.state, "free");
  assert.equal(acquired.BUILD_SLOT, "1");

  const text = run(fixture, ["status"]);
  assert.equal(text.status, 0, text.stderr);
  assert.match(text.stdout, /^slot 1\s+leased\s+pid [0-9]+/m);
  assert.match(text.stdout, /^slot 2\s+free\s+pid -/m);
});

test("acquire exits 3 when the disk guard cannot be satisfied", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["acquire", "--simulator", UDID], {
    PARENTODO_BUILD_SLOT_MIN_FREE_GB: "1000000000",
  });
  assert.equal(result.status, 3, result.stdout + result.stderr);
  assert.match(result.stderr, /GB free on .*DerivedData/);
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
});

test("release is idempotent for an absent slot", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["release", "--slot", "2"]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, "");
});

test("acquire --json prints the lease as JSON", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["acquire", "--json", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stderr);
  const lease = JSON.parse(result.stdout);
  assert.deepEqual(lease, {
    slot: 1,
    port_offset: 10,
    simulator_id: UDID,
    derived_data: derivedPath(fixture, 1),
  });
});

test("acquire without --simulator prefers a booted iPhone and never one another slot claims", (t) => {
  const fixture = makeFixture(t);
  const listing = path.join(fixture.root, "simctl.json");
  fs.writeFileSync(listing, JSON.stringify(SIMCTL_JSON));
  const simctlEnv = { FAKE_SIMCTL_JSON: listing };
  const picks = [];
  for (const slots of ["3", "3", "3"]) {
    const result = run(fixture, ["acquire", "--slots", slots], simctlEnv);
    assert.equal(result.status, 0, result.stderr);
    picks.push(parseAssignments(result.stdout).PARENTODO_SIMULATOR_ID);
  }
  assert.deepEqual(picks, ["aaaaaaaa-1111-1111-1111-111111111111", UDID, OTHER_UDID]);

  const fourth = run(fixture, ["acquire", "--slots", "4"], simctlEnv);
  assert.equal(fourth.status, 2, fourth.stdout + fourth.stderr);
  assert.match(fourth.stderr, /no free iPhone simulator/);
});

test("run exports the leased slot to the command and frees it afterwards", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["run", "--", "printenv", "BUILD_SLOT"], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(result.stdout, "1\n");
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("run returns the command exit status and still frees the slot", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["run", "--", "sh", "-c", "exit 7"], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(result.status, 7, result.stdout + result.stderr);
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("run --keep-derived-data keeps the derived data and frees the slot", (t) => {
  const fixture = makeFixture(t);
  const r = run(fixture, ["run", "--keep-derived-data", "--", "sh", "-c", 'mkdir -p "$XCODEBUILD_DERIVED_DATA_PATH"'], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.ok(fs.existsSync(derivedPath(fixture, 1)), "slot derived data was deleted");
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("run --keep-derived-data still frees the slot when the command fails", (t) => {
  const fixture = makeFixture(t);
  const r = run(fixture, ["run", "--keep-derived-data", "--", "sh", "-c", 'mkdir -p "$XCODEBUILD_DERIVED_DATA_PATH"; exit 7'], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(r.status, 7, r.stdout + r.stderr);
  assert.ok(fs.existsSync(derivedPath(fixture, 1)), "kept derived data was deleted");
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("a plain run deletes the slot derived data", (t) => {
  const fixture = makeFixture(t);
  const r = run(fixture, ["run", "--", "sh", "-c", 'mkdir -p "$XCODEBUILD_DERIVED_DATA_PATH"'], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.existsSync(derivedPath(fixture, 1)), false, "slot derived data survived a plain run");
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("run keeps an explicit caller simulator and derived data path", (t) => {
  const fixture = makeFixture(t);
  const derived = path.join(fixture.root, "caller-dd");
  const env = { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: OTHER_UDID, XCODEBUILD_DERIVED_DATA_PATH: derived };
  const r = run(fixture, ["run", "--", "sh", "-c", 'printf "%s|%s\\n" "$PARENTODO_SIMULATOR_ID" "$XCODEBUILD_DERIVED_DATA_PATH"'], env);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(r.stdout, `${OTHER_UDID}|${derived}\n`);
  assert.equal(slotStates(fixture)[0].state, "free");
});

// The user keeps simulators booted: a reboot per run costs a ~90 s boot and icon-cache storm on the Intel Macs.
test("run keeps the leased simulator booted when the lease ends", (t) => {
  const fixture = makeFixture(t);
  const shutdownLog = path.join(fixture.root, "shutdown.log");
  const r = run(fixture, ["run", "--", "true"], {
    PARENTODO_SIMULATOR_ID: UDID, FAKE_SIMCTL_BOOTED: UDID, FAKE_SIMCTL_LOG: shutdownLog,
  });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.existsSync(shutdownLog), false, "the leased simulator was shut down");
  assert.match(r.stderr, new RegExp(`kept ${UDID} booted`));
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("release keeps the leased simulator booted", (t) => {
  const fixture = makeFixture(t);
  const shutdownLog = path.join(fixture.root, "shutdown.log");
  assert.equal(run(fixture, ["acquire", "--simulator", UDID]).status, 0);

  const r = run(fixture, ["release", "--slot", "1"], { FAKE_SIMCTL_BOOTED: UDID, FAKE_SIMCTL_LOG: shutdownLog });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(fs.existsSync(shutdownLog), false, "the leased simulator was shut down");
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false);
});

test("run returns the wrapped command exit code and keeps the simulator booted", (t) => {
  const fixture = makeFixture(t);
  const shutdownLog = path.join(fixture.root, "shutdown.log");
  const r = run(fixture, ["run", "--", "sh", "-c", "exit 7"], {
    PARENTODO_SIMULATOR_ID: UDID, FAKE_SIMCTL_BOOTED: UDID, FAKE_SIMCTL_LOG: shutdownLog,
  });
  assert.equal(r.status, 7, r.stdout + r.stderr);
  assert.equal(fs.existsSync(shutdownLog), false);
  assert.equal(slotStates(fixture)[0].state, "free");
});

test("run without -- and a command exits 4", (t) => {
  const fixture = makeFixture(t);
  for (const args of [["run"], ["run", "--"], ["run", "printenv", "BUILD_SLOT"]]) {
    const result = run(fixture, args);
    assert.equal(result.status, 4, `${args.join(" ")} exited ${result.status}`);
  }
  assert.equal(fs.existsSync(fixture.stateDir), false, "a usage error created slot state");
});

test("release keeps a simulator another live lease holds", (t) => {
  const fixture = makeFixture(t);
  const shutdownLog = path.join(fixture.root, "shutdown.log");
  const owner = { owner: process.pid, owner_parent: process.ppid, repo: fs.realpathSync(fixture.repo), simulator: UDID, acquired_at: Math.floor(Date.now() / 1000) };
  writeSlot(fixture, 1, { ...owner, offset: 10, derived_data: derivedPath(fixture, 1) });
  writeSlot(fixture, 2, { ...owner, offset: 20, derived_data: derivedPath(fixture, 2) });

  const r = run(fixture, ["release", "--slot", "2"], { FAKE_SIMCTL_BOOTED: UDID, FAKE_SIMCTL_LOG: shutdownLog });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stderr, new RegExp(`kept ${UDID} booted`));
  assert.equal(fs.existsSync(shutdownLog), false, "a simulator held by another lease was shut down");
  assert.ok(fs.existsSync(path.join(fixture.stateDir, "slot-1")), "the other lease record was removed");
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-2")), false);
});

test("status sees the slot leased while run holds it", async (t) => {
  const fixture = makeFixture(t);
  const shutdownLog = path.join(fixture.root, "shutdown.log");
  const child = spawn("bash", [fixture.script, "run", "--", "sh", "-c", "printf 'READY\\n'; sleep 300"], {
    env: envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl, FAKE_SIMCTL_BOOTED: UDID, FAKE_SIMCTL_LOG: shutdownLog }), stdio: ["ignore", "pipe", "pipe"], detached: true,
  });
  fixture.adopt(child.pid);
  let stdout = "";
  let stderr = "";
  let markReady;
  const ready = new Promise((resolve, reject) => {
    markReady = resolve;
    child.on("exit", (code) => reject(new Error(`run exited ${code} before READY: ${stderr}`)));
  });
  child.stdout.on("data", (chunk) => { stdout += chunk.toString(); if (stdout.includes("READY\n")) markReady(); });
  child.stderr.on("data", (chunk) => { stderr += chunk.toString(); });
  await ready;
  assert.equal(slotStates(fixture)[0].state, "leased");
  const exited = once(child, "exit");
  process.kill(-child.pid, "SIGTERM");
  const [code] = await exited;
  assert.equal(code, 143, stderr);
  assert.equal(slotStates(fixture)[0].state, "free");
  assert.equal(fs.existsSync(shutdownLog), false, "a signalled run shut its simulator down");
});

test("usage errors exit 4", (t) => {
  const fixture = makeFixture(t);
  for (const args of [["acquire", "--simulator", "not-a-udid"], ["acquire", "--slots", "0", "--simulator", UDID],
    ["acquire", "--bogus"], ["release", "--slot", "x"], []]) assert.equal(run(fixture, args).status, 4, args.join(" "));
});

// Offset 60 put the functions emulator on 5061, a fetch bad port, so every HTTP call from Node failed.
test("acquire skips an offset that would put an emulator on a fetch bad port", (t) => {
  const fixture = makeFixture(t);
  const owner = { owner: process.pid, owner_parent: process.ppid, repo: fs.realpathSync(fixture.repo), acquired_at: Math.floor(Date.now() / 1000) };
  [10, 20, 30, 40, 50].forEach((offset, i) => writeSlot(fixture, i + 1, { ...owner, offset, simulator: `0000000${i}-0000-0000-0000-000000000000`, derived_data: derivedPath(fixture, i + 1) }));
  const result = run(fixture, ["acquire", "--slots", "6", "--simulator", UDID]);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(parseAssignments(result.stdout).PARENTODO_EMULATOR_PORT_OFFSET, "70");
});

// Review follow-up to M3: kept-booted devices are preferred, so one a unit run of another lane is using
// (no slot, no UI lock, only a live xcodebuild) must not be handed out.
test("acquire without --simulator skips a booted iPhone that a live xcodebuild is using", (t) => {
  const fixture = makeFixture(t);
  const listing = path.join(fixture.root, "simctl.json");
  fs.writeFileSync(listing, JSON.stringify(SIMCTL_JSON));
  const result = run(fixture, ["acquire", "--slots", "3"], {
    FAKE_SIMCTL_JSON: listing,
    FAKE_PS_OUTPUT: "4242 xcodebuild test-without-building -destination platform=iOS Simulator,id=aaaaaaaa-1111-1111-1111-111111111111",
  });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(parseAssignments(result.stdout).PARENTODO_SIMULATOR_ID, UDID);
});

function startUiRun(fixture, command, extraEnv) {
  const child = spawn("bash", [fixture.script, "run", "--ui", "--", "bash", "-c", command], {
    env: envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl, ...extraEnv }), detached: true, stdio: ["ignore", "pipe", "pipe"],
  });
  fixture.adopt(child.pid);
  const run = { child, stdout: "", stderr: "", exited: once(child, "exit") };
  child.stdout.on("data", (chunk) => { run.stdout += chunk; });
  child.stderr.on("data", (chunk) => { run.stderr += chunk; });
  return run;
}

async function until(predicate, what, ms = 600000) {
  const end = Date.now() + ms;
  while (!predicate()) {
    assert.ok(Date.now() < end, `timed out waiting for ${what}`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

function uiRecords(fixture) {
  return fs.readdirSync(path.join(fixture.root, "tmp")).filter((name) => name.startsWith("parentodo-ui-") && name !== "parentodo-ui-admit.lock");
}

// Parent decision: a UI run over the cap queued inside xcodebuild-test.sh while it held a build slot, a simulator
// and a started emulator suite. The queue is now the first thing `run --ui` does, so a queued run holds nothing.
test("run --ui over the cap queues before it takes a slot, a simulator or starts its command", async (t) => {
  const fixture = makeFixture(t);
  const fifo = path.join(fixture.root, "first.fifo");
  execFileSync("mkfifo", [fifo]);
  const first = startUiRun(fixture, `echo FIRST; read -r _ < '${fifo}'`, { PARENTODO_SIMULATOR_ID: UDID });
  await until(() => first.stdout.includes("FIRST"), `first run to start: ${first.stderr}`);

  const second = startUiRun(fixture, "echo SECOND", { PARENTODO_SIMULATOR_ID: OTHER_UDID });
  await until(() => /waiting for a UI run slot/.test(second.stderr), `second run to queue: ${second.stderr}`);

  assert.equal(second.stdout, "", "the queued run started its command");
  assert.deepEqual(slotStates(fixture).filter((slot) => slot.state === "leased").length, 1, "the queued run leased a slot");
  assert.deepEqual(uiRecords(fixture).filter((name) => name.includes(OTHER_UDID)), [], "the queued run took its device lock");
  assert.equal(uiRecords(fixture).filter((name) => name.startsWith("parentodo-ui-run-")).length, 1);

  fs.writeFileSync(fifo, "go\n");
  assert.equal((await first.exited)[0], 0, first.stderr);
  assert.equal((await second.exited)[0], 0, second.stderr);
  assert.match(second.stdout, /SECOND/);
  assert.deepEqual(uiRecords(fixture), []);
});

test("a queued run --ui gives up at its wait timeout without leasing anything", async (t) => {
  const fixture = makeFixture(t);
  const fifo = path.join(fixture.root, "first.fifo");
  execFileSync("mkfifo", [fifo]);
  const first = startUiRun(fixture, `echo FIRST; read -r _ < '${fifo}'`, { PARENTODO_SIMULATOR_ID: UDID });
  await until(() => first.stdout.includes("FIRST"), `first run to start: ${first.stderr}`);

  const second = startUiRun(fixture, "echo SECOND", { PARENTODO_SIMULATOR_ID: OTHER_UDID, PARENTODO_UI_TEST_WAIT_SECONDS: "1" });
  const [code] = await second.exited;
  assert.equal(code, 2, second.stderr);
  assert.match(second.stderr, /gave up after \d+s waiting for a UI run slot.*at most 1 \(ui-test-max-concurrent\)/);
  assert.equal(second.stdout, "");
  assert.equal(slotStates(fixture).filter((slot) => slot.state === "leased").length, 1);
  fs.writeFileSync(fifo, "go\n");
  await first.exited;
});

test("the device lock taken inside an admitted run --ui does not count against the cap again", async (t) => {
  const fixture = makeFixture(t);
  const lib = path.join(path.dirname(fixture.script), "lib", "ui-test-lock.sh");
  const run = startUiRun(fixture, `source '${lib}'; ui_test_lock_acquire "$PARENTODO_SIMULATOR_ID" inner && echo INNER`,
    { PARENTODO_SIMULATOR_ID: UDID, PARENTODO_UI_TEST_WAIT_SECONDS: "1" });
  const [code] = await run.exited;
  assert.equal(code, 0, run.stderr);
  assert.match(run.stdout, /INNER/);
});

test("run --ui without a simulator picks an iPhone 12, the UI test device type", async (t) => {
  const fixture = makeFixture(t);
  const listing = path.join(fixture.root, "iphone12.json");
  const twelve = "cccccccc-1212-1212-1212-121212121212";
  fs.writeFileSync(listing, JSON.stringify({ devices: { "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [
    ...SIMCTL_JSON.devices["com.apple.CoreSimulator.SimRuntime.iOS-18-0"],
    { udid: twelve, isAvailable: true, state: "Shutdown", name: "Pool iPhone 12 A", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-12" },
  ] } }));
  const run = startUiRun(fixture, 'echo "SIM=$PARENTODO_SIMULATOR_ID"', { FAKE_SIMCTL_JSON: listing });
  const [code] = await run.exited;
  assert.equal(code, 0, run.stderr);
  assert.match(run.stdout, new RegExp(`SIM=${twelve}`));
});

// The M4 (LocalHostName Jasons-MacBook-Air) tests only on the iPhone Duo: an M4 agent once booted an iPhone 12 there.
const DUO = "dddddddd-0000-4000-8000-00000000d0d0";
const TWELVE = "cccccccc-1212-1212-1212-121212121212";
// A fresh worktree has no generated Xcode project. On the imac a run waited 1.5 h for a slot, and then xcodebuild exited 74
// on the missing project.pbxproj (2026-11-26). A fake xcodebuild records that it ran.
function projectCase(t, { generated, ymlNewer = false }) {
  const fixture = makeFixture(t);
  const ios = path.join(fixture.root, "ios");
  fs.mkdirSync(path.join(ios, "App.xcodeproj"), { recursive: true });
  fs.writeFileSync(path.join(ios, "project.yml"), "name: App\n");
  if (generated) fs.writeFileSync(path.join(ios, "App.xcodeproj", "project.pbxproj"), "{}\n");
  const old = new Date(Date.now() - 3600 * 1000);
  if (generated) fs.utimesSync(path.join(ios, ymlNewer ? "App.xcodeproj/project.pbxproj" : "project.yml"), old, old);
  const ran = path.join(fixture.root, "xcodebuild-ran");
  linkBody(path.join(fixture.binDir, "xcodebuild"), `#!/bin/bash\n: > ${shq(ran)}\nexit 0\n`);
  const result = run(fixture, ["run", "--", "xcodebuild", "build", "-project", path.join(ios, "App.xcodeproj"), "-scheme", "App"], { FAKE_SIMCTL_JSON: fixture.simctl });
  return { fixture, ios, result, ran: fs.existsSync(ran) };
}

test("run refuses an xcodebuild whose project has no generated project.pbxproj before it leases a slot, and names the Fix", (t) => {
  const { fixture, ios, result, ran } = projectCase(t, { generated: false });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`build-slot run: ${ios}/App\\.xcodeproj/project\\.pbxproj is missing: this worktree has no generated Xcode project.*Fix: .*\\(cd ${ios} && xcodegen generate\\)`));
  assert.equal(ran, false, "xcodebuild ran");
  assert.ok(slotStates(fixture).every((slot) => slot.state === "free"), "a refused run leased a slot");
});

test("run refuses an xcodebuild whose project.yml is newer than the generated project before it leases a slot", (t) => {
  const { fixture, result, ran } = projectCase(t, { generated: true, ymlNewer: true });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, /project\.yml is newer than .*project\.pbxproj.*Fix: run \(cd .* && xcodegen generate\)/);
  assert.equal(ran, false, "xcodebuild ran");
  assert.ok(slotStates(fixture).every((slot) => slot.state === "free"), "a refused run leased a slot");
});

test("run runs an xcodebuild whose generated project is current", (t) => {
  const { result, ran } = projectCase(t, { generated: true });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(ran, true, "xcodebuild did not run");
});

function m4Fixture(t) {
  const fixture = makeFixture(t);
  const listing = path.join(fixture.root, "m4.json");
  fs.writeFileSync(listing, JSON.stringify({ devices: { "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [
    { udid: TWELVE, isAvailable: true, state: "Booted", name: "iPhone 12", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-12" },
    ...SIMCTL_JSON.devices["com.apple.CoreSimulator.SimRuntime.iOS-18-0"],
    { udid: DUO, isAvailable: true, state: "Shutdown", name: "iPhone Duo", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" },
  ] } }));
  return { fixture, env: { FAKE_SIMCTL_JSON: listing, FAKE_LOCAL_HOSTNAME: "Jasons-MacBook-Air" } };
}

test("on the M4, acquire refuses a simulator other than the iPhone Duo and names the Duo in the Fix", (t) => {
  const { fixture, env } = m4Fixture(t);
  const result = run(fixture, ["acquire", "--simulator", TWELVE], env);
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`build-slot: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${TWELVE} is iPhone 12\\. Fix: .*PARENTODO_SIMULATOR_ID=${DUO}`));
  assert.equal(result.stdout, "");
  assert.ok(slotStates(fixture).every((slot) => slot.state === "free"), "a refused acquire leased a slot");
});

test("on the M4, acquire and run --ui without a simulator lease the iPhone Duo, never the booted iPhone 12", async (t) => {
  const { fixture, env } = m4Fixture(t);
  const acquired = run(fixture, ["acquire"], env);
  assert.equal(acquired.status, 0, acquired.stderr);
  assert.equal(parseAssignments(acquired.stdout).PARENTODO_SIMULATOR_ID, DUO);
  writeSlot(fixture, 1, { owner: deadPid() });
  const ui = startUiRun(fixture, 'echo "SIM=$PARENTODO_SIMULATOR_ID"', env);
  const [code] = await ui.exited;
  assert.equal(code, 0, ui.stderr);
  assert.match(ui.stdout, new RegExp(`SIM=${DUO}`));
});

test("on the M4, run with PARENTODO_SIMULATOR_ID set to the Duo runs the command", (t) => {
  const { fixture, env } = m4Fixture(t);
  const result = run(fixture, ["run", "--", "printenv", "PARENTODO_SIMULATOR_ID"], { ...env, PARENTODO_SIMULATOR_ID: DUO });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, `${DUO}\n`);
});

test("on another Mac an explicit iPhone 12 is still accepted", (t) => {
  const { fixture, env } = m4Fixture(t);
  const result = run(fixture, ["acquire", "--simulator", TWELVE], { ...env, FAKE_LOCAL_HOSTNAME: "Jasons-MacBook-Pro" });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(parseAssignments(result.stdout).PARENTODO_SIMULATOR_ID, TWELVE);
});

// Two agents once drove the Duo at the same time: one through a direct xcodebuild, outside any slot.
test("acquire refuses at once a named simulator that a live xcodebuild outside any slot is using", (t) => {
  const fixture = makeFixture(t);
  const result = run(fixture, ["acquire", "--simulator", UDID], {
    FAKE_SIMCTL_JSON: fixture.simctl,
    FAKE_PS_OUTPUT: `4242 xcodebuild test -destination platform=iOS Simulator,id=${UDID}`,
  });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`build-slot: simulator ${UDID} is already in use by xcodebuild pid 4242, which holds no build slot\\. Fix: `));
  assert.ok(slotStates(fixture).every((slot) => slot.state === "free"));
});

function startWaiter(fixture, args, extraEnv) {
  const child = spawn("bash", [fixture.script, ...args], { env: envFor(fixture, extraEnv), stdio: ["ignore", "pipe", "pipe"], detached: true });
  fixture.adopt(child.pid);
  const waiter = { child, stdout: "", stderr: "", exited: once(child, "exit") };
  child.stdout.on("data", (chunk) => { waiter.stdout += chunk; });
  child.stderr.on("data", (chunk) => { waiter.stderr += chunk; });
  return waiter;
}

// Lead request: run exited 2 on "already leased", and agents then bypassed build-slot or gave up.
test("run waits while another live lane leases its simulator, says who holds it, and runs once it is free", async (t) => {
  const fixture = makeFixture(t);
  const lane = startLane(fixture, 300, { FAKE_SIMCTL_JSON: fixture.simctl });
  await lane.ready;
  const sim = readField(fixture, 1, "simulator");
  const waiter = startWaiter(fixture, ["run", "--", "echo", "RAN"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: sim, BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" });
  await until(() => /waiting for simulator/.test(waiter.stderr), `run to wait: ${waiter.stderr}`);
  assert.match(waiter.stderr, new RegExp(`build-slot: simulator ${sim} is leased by slot 1 \\(pid \\d+, repo .*\\); waiting for simulator`));
  assert.equal(waiter.stdout, "", "the waiting run started its command");
  stopLane(lane);
  const [code] = await waiter.exited;
  assert.equal(code, 0, waiter.stderr);
  assert.equal(waiter.stdout, "RAN\n");
});

test("run gives up after BUILD_SLOT_WAIT_SECONDS, and --no-wait refuses at once as before", async (t) => {
  const fixture = makeFixture(t);
  const lane = startLane(fixture, 300, { FAKE_SIMCTL_JSON: fixture.simctl });
  await lane.ready;
  const sim = readField(fixture, 1, "simulator");
  const env = { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: sim, BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" };
  const timed = run(fixture, ["run", "--", "echo", "RAN"], { ...env, BUILD_SLOT_WAIT_SECONDS: "1" });
  assert.equal(timed.status, 2, timed.stderr);
  assert.match(timed.stderr, new RegExp(`build-slot: gave up after \\d+s waiting for simulator ${sim}, leased by slot 1 \\(pid \\d+.*Fix: `));
  assert.equal(timed.stdout, "");
  const refused = run(fixture, ["run", "--no-wait", "--", "echo", "RAN"], env);
  assert.equal(refused.status, 2, refused.stderr);
  assert.match(refused.stderr, new RegExp(`build-slot: simulator ${sim} is already leased by slot 1`));
  assert.doesNotMatch(refused.stderr, /waiting for simulator/);
  assert.equal(refused.stdout, "");
});

test("run takes a simulator whose leasing lane died, without waiting", (t) => {
  const fixture = makeFixture(t);
  writeSlot(fixture, 1, { owner: deadPid(), offset: 10, simulator: UDID, derived_data: derivedPath(fixture, 1), acquired_at: 1 });
  const result = run(fixture, ["run", "--", "echo", "RAN"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID, BUILD_SLOT_WAIT_SECONDS: "1" });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, "RAN\n");
  assert.doesNotMatch(result.stderr, /waiting for simulator/);
});

// A unit run under ~/.local/bin/buildslot holds no lease, so run waits for its xcodebuild instead of refusing.
test("run waits for a simulator a live xcodebuild outside any slot is using, and gives up naming its pid", (t) => {
  const fixture = makeFixture(t);
  // 3 s, not 1: bash SECONDS counts whole seconds, so with 1 a first pass that crossed a second boundary gave up before it
  // printed the waiting line (failed once in a loaded full-file run on opti, round 3).
  const result = run(fixture, ["run", "--", "echo", "RAN"], {
    FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID, BUILD_SLOT_WAIT_SECONDS: "3", BUILD_SLOT_WAIT_POLL_SECONDS: "0.2",
    FAKE_PS_OUTPUT: `4242 xcodebuild test -destination platform=iOS Simulator,id=${UDID}`,
  });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`build-slot: simulator ${UDID} is in use by xcodebuild pid 4242, which holds no build slot; waiting for simulator`));
  assert.match(result.stderr, new RegExp(`build-slot: gave up after \\d+s waiting for simulator ${UDID}, in use by xcodebuild pid 4242`));
  assert.equal(result.stdout, "");
});

test("on the M4, run with no simulator set waits for the Duo another lane leases, then runs on it", async (t) => {
  const { fixture, env } = m4Fixture(t);
  const lane = startLane(fixture, 300, env);
  await lane.ready;
  assert.equal(readField(fixture, 1, "simulator"), DUO);
  const waiter = startWaiter(fixture, ["run", "--", "printenv", "PARENTODO_SIMULATOR_ID"], { ...env, BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" });
  await until(() => /waiting for simulator/.test(waiter.stderr), `run to wait: ${waiter.stderr}`);
  assert.match(waiter.stderr, new RegExp(`build-slot: simulator ${DUO} is leased by slot 1`));
  stopLane(lane);
  const [code] = await waiter.exited;
  assert.equal(code, 0, waiter.stderr);
  assert.equal(waiter.stdout, `${DUO}\n`);
});

// Review blocker: a run whose own command line holds "xcodebuild ... id=<U>" found its own ancestors (the calling shell,
// build-slot itself) as "xcodebuild pid N, which holds no build slot", waited the full hour and gave up. Real ps here.
function freshUdid() { return `${crypto.randomUUID().slice(0, 24)}${String(process.pid).padStart(12, "0").slice(-12)}`.toUpperCase(); }
test("run never waits for itself when its own command line names xcodebuild and the simulator (real process tree)", (t) => {
  const fixture = makeFixture(t);
  const udid = freshUdid();
  linkBody(path.join(fixture.root, "bin", "xcodebuild"), '#!/bin/bash\necho "XCODEBUILD RAN $*"\n');
  const command = `${shq(fixture.script)} run -- xcodebuild test -scheme Parentodo -destination "platform=iOS Simulator,id=${udid}"`;
  const result = spawnSync("bash", ["-c", command], {
    env: envFor(fixture, { FAKE_PS_REAL: "1", FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: udid, BUILD_SLOT_WAIT_SECONDS: "3", BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" }),
    encoding: "utf8", timeout: 300000,
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, new RegExp(`XCODEBUILD RAN test -scheme Parentodo -destination platform=iOS Simulator,id=${udid}`));
  assert.doesNotMatch(result.stderr, /waiting for simulator|holds no build slot/);
});

test("run still waits for a real xcodebuild process on its simulator, names its pid, and runs once it ends (real process tree)", async (t) => {
  const fixture = makeFixture(t);
  const udid = freshUdid();
  const fakeXcode = path.join(fixture.root, "xcode-bin");
  fs.mkdirSync(fakeXcode);
  // ps names a process by the file it was started from, so bash started as .../xcodebuild is an xcodebuild to ps.
  fs.symlinkSync("/bin/bash", path.join(fakeXcode, "xcodebuild"));
  const holder = spawn(path.join(fakeXcode, "xcodebuild"), ["-c", "sleep 60; :", "test", "-destination", `platform=iOS Simulator,id=${udid}`], { stdio: "ignore", detached: true });
  fixture.adopt(holder.pid);
  const holderExited = once(holder, "exit");
  await until(() => spawnSync("/bin/ps", ["-o", "comm=", "-p", String(holder.pid)], { encoding: "utf8" }).stdout.trim().endsWith("/xcodebuild"), "the fake xcodebuild to start");
  const waiter = startWaiter(fixture, ["run", "--", "echo", "RAN"], { FAKE_PS_REAL: "1", FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: udid, BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" });
  await until(() => /waiting for simulator/.test(waiter.stderr), `run to wait: ${waiter.stderr}`);
  assert.match(waiter.stderr, new RegExp(`simulator ${udid} is in use by xcodebuild pid ${holder.pid}, which holds no build slot; waiting for simulator`));
  assert.equal(waiter.stdout, "", "the waiting run started its command");
  holder.kill("SIGKILL");
  await holderExited;
  const [code] = await waiter.exited;
  assert.equal(code, 0, waiter.stderr);
  assert.equal(waiter.stdout, "RAN\n");
});

// Review should-fix 4: the lease of a run belonged to its caller, so a killed run kept the simulator until the caller
// exited, and a run whose caller exited first lost its lease while it still ran.
test("a run's lease belongs to the run: killed, it frees the simulator although its caller lives on", async (t) => {
  const fixture = makeFixture(t);
  const first = startWaiter(fixture, ["run", "--", "sleep", "60"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID });
  await until(() => fs.existsSync(path.join(fixture.stateDir, "slot-1", "owner")), "the first run to lease");
  assert.equal(readField(fixture, 1, "owner"), String(first.child.pid), "the lease names the run, not its caller");
  let sleeper = "";
  await until(() => (sleeper = spawnSync("/usr/bin/pgrep", ["-x", "-P", String(first.child.pid), "sleep"], { encoding: "utf8" }).stdout.trim()) !== "", `the first run to start its command: ${first.stderr}`);
  first.child.kill("SIGKILL");
  await first.exited;
  process.kill(Number(sleeper), "SIGKILL");
  const second = run(fixture, ["run", "--", "echo", "RAN"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID, BUILD_SLOT_WAIT_SECONDS: "2", BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" });
  assert.equal(second.status, 0, second.stderr);
  assert.equal(second.stdout, "RAN\n");
  assert.doesNotMatch(second.stderr, /waiting for simulator/);
});

test("a run's lease belongs to the run: its caller exits first, and the simulator stays leased until the run ends", async (t) => {
  const fixture = makeFixture(t);
  const marker = path.join(fixture.root, "run.pid");
  const env = envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID });
  // Detached, the caller leads a group that outlives it and holds the backgrounded run, so the fixture can stop the run.
  const caller = spawn("bash", ["-c", `${shq(fixture.script)} run -- sleep 60 >/dev/null 2>&1 & echo $! > ${shq(marker)}`], { env, stdio: "ignore", detached: true });
  fixture.adopt(caller.pid);
  assert.equal((await once(caller, "exit"))[0], 0);
  const runPid = Number(fs.readFileSync(marker, "utf8").trim());
  await until(() => fs.existsSync(path.join(fixture.stateDir, "slot-1", "owner")), "the detached run to lease");
  const refused = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(refused.status, 2, refused.stdout + refused.stderr);
  assert.match(refused.stderr, new RegExp(`simulator ${UDID} is already leased by slot 1 \\(pid ${runPid}, repo .*, held for \\d+s\\)`));
});

// Review N0: local-build's replay lease came from a bare acquire, so it belonged to the build's shell alone; a SIGKILL of
// that shell freed the simulator while the replay lane it had started still drove it.
test("a lease held for a process outlives a SIGKILL of the leasing shell until that process ends", async (t) => {
  const fixture = makeFixture(t);
  const marker = path.join(fixture.root, "lane.pid");
  const env = envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl });
  const script = [
    `eval "$(${shq(fixture.script)} acquire --simulator ${UDID})" || exit 9`,
    "sleep 60 & lane=$!",
    `${shq(fixture.script)} hold --slot "$BUILD_SLOT" --pid "$lane" || exit 8`,
    `echo "$lane" > ${shq(marker)}`,
    "wait",
  ].join("\n");
  const shell = spawn("bash", ["-c", script], { env, stdio: "ignore", detached: true });
  fixture.adopt(shell.pid);
  const exited = once(shell, "exit");
  await until(() => fs.existsSync(marker) && fs.readFileSync(marker, "utf8").trim() !== "", "the shell to lease and hold for its lane");
  const lane = Number(fs.readFileSync(marker, "utf8").trim());
  process.kill(shell.pid, "SIGKILL");
  await exited;
  const refused = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(refused.status, 2, refused.stdout + refused.stderr);
  assert.match(refused.stderr, new RegExp(`simulator ${UDID} is already leased by slot 1 \\(pid \\d+, repo .*, command pid ${lane}, held for \\d+s\\)`));
  process.kill(lane, "SIGKILL");
  await until(() => { try { process.kill(lane, 0); return false; } catch { return true; } }, "the lane to exit");
  const granted = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(granted.status, 0, granted.stderr);
  assert.match(granted.stdout, new RegExp(`PARENTODO_SIMULATOR_ID=${UDID}`));
});

test("hold refuses a slot this shell does not lease and a pid that is not alive", (t) => {
  const fixture = makeFixture(t);
  const leased = spawnSync("bash", ["-c", `${shq(fixture.script)} acquire --simulator ${UDID} >/dev/null && ${shq(fixture.script)} hold --slot 1 --pid ${deadPid()}`], { encoding: "utf8", env: envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl }) });
  assert.equal(leased.status, 5, leased.stderr);
  assert.match(leased.stderr, /pid \d+ is not alive; nothing recorded for slot 1/);
  const other = spawnSync("bash", ["-c", `${shq(fixture.script)} hold --slot 1 --pid ${process.pid}; exit $?`], { encoding: "utf8", env: envFor(fixture) });
  assert.equal(other.status, 5, other.stderr);
  assert.match(other.stderr, /slot 1 is not leased to this shell; nothing recorded/);
});

// Review should-fix 5: waiters polled and whoever took the lock first won, so one could lose every round to later ones.
test("waiters for one simulator take it in arrival order, even when a later one polls faster", async (t) => {
  const fixture = makeFixture(t);
  const lane = startLane(fixture, 300, { FAKE_SIMCTL_JSON: fixture.simctl });
  await lane.ready;
  const sim = readField(fixture, 1, "simulator");
  const order = path.join(fixture.root, "order");
  const waiterFor = (name, poll) => startWaiter(fixture, ["run", "--", "bash", "-c", `echo ${name} >> ${shq(order)}`], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: sim, BUILD_SLOT_WAIT_POLL_SECONDS: poll });
  const first = waiterFor("FIRST", "1");
  await until(() => /waiting for simulator/.test(first.stderr), `the first waiter to queue: ${first.stderr}`);
  const second = waiterFor("SECOND", "0.05");
  await until(() => /waiting for simulator/.test(second.stderr), `the second waiter to queue: ${second.stderr}`);
  stopLane(lane);
  const [[a], [b]] = await Promise.all([first.exited, second.exited]);
  assert.equal(a, 0, first.stderr);
  assert.equal(b, 0, second.stderr);
  assert.equal(fs.readFileSync(order, "utf8"), "FIRST\nSECOND\n");
});

test("a free simulator with a live waiter queued for it is refused to a newcomer, and a dead waiter's ticket is dropped", (t) => {
  const fixture = makeFixture(t);
  const queue = path.join(fixture.stateDir, "queue");
  fs.mkdirSync(queue, { recursive: true });
  fs.writeFileSync(path.join(queue, `0000000007.${process.pid}`), `${UDID}\n${process.pid}\n${lockStart(process.pid)}\n`);
  const refused = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(refused.status, 2, refused.stdout + refused.stderr);
  assert.match(refused.stderr, new RegExp(`build-slot: simulator ${UDID} is already promised to pid ${process.pid}, which has waited for it longer\\. Fix: `));
  const dead = deadPid();
  fs.rmSync(path.join(queue, `0000000007.${process.pid}`));
  fs.writeFileSync(path.join(queue, `0000000008.${dead}`), `${UDID}\n${dead}\n\n`);
  const taken = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl });
  assert.equal(taken.status, 0, taken.stderr);
  assert.deepEqual(fs.readdirSync(queue), [], "the dead waiter's ticket is still queued");
});

// Imac gate flake (build-slot.test.js:280, "lock is held by <pid> after 30s") and review 9: the lock trusted kill -0 alone.
function lockStart(pid) { return execFileSync("/bin/ps", ["-o", "lstart=", "-p", String(pid)], { encoding: "utf8", env: { ...process.env, LC_ALL: "C", TZ: "UTC0" } }).trim(); }
function holdLock(fixture, [pid, start]) {
  fs.mkdirSync(path.join(fixture.stateDir, "lock"), { recursive: true });
  if (pid !== undefined) fs.writeFileSync(path.join(fixture.stateDir, "lock", "holder"), `${pid}\n`);
  if (start !== undefined) fs.writeFileSync(path.join(fixture.stateDir, "lock", "holder_start"), `${start}\n`);
}

test("a lock whose holder pid now belongs to another process (another start time) is taken over at once", (t) => {
  const fixture = makeFixture(t);
  holdLock(fixture, [process.pid, "Mon Jan  1 00:00:00 2001"]);
  const result = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_LOCK_TIMEOUT_SECONDS: "5" });
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(result.stderr, /lock .* is held/);
});

test("a lock whose holder died before writing its pid is taken over once it is ten seconds old", (t) => {
  const fixture = makeFixture(t);
  holdLock(fixture, []);
  const old = new Date(Date.now() - 60000);
  fs.utimesSync(path.join(fixture.stateDir, "lock"), old, old);
  const result = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_LOCK_TIMEOUT_SECONDS: "5" });
  assert.equal(result.status, 0, result.stderr);
});

test("a live holder that keeps the lock past BUILD_SLOT_LOCK_TIMEOUT_SECONDS is still reported by pid (exit 2)", (t) => {
  const fixture = makeFixture(t);
  holdLock(fixture, [process.pid, lockStart(process.pid)]);
  const result = run(fixture, ["acquire", "--simulator", UDID], { FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_LOCK_TIMEOUT_SECONDS: "1" });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`build-slot: lock .*/lock is held by ${process.pid} \\(.*node.*\\) after 1s; a healthy holder keeps it for under a second\\. Fix: `));
  assert.equal(result.stdout, "");
});

test("a waiting run outlasts a slow lock holder: a lock timeout counts as waiting, not as failure", async (t) => {
  const fixture = makeFixture(t);
  holdLock(fixture, [process.pid, lockStart(process.pid)]);
  const waiter = startWaiter(fixture, ["run", "--", "echo", "RAN"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID, BUILD_SLOT_LOCK_TIMEOUT_SECONDS: "1", BUILD_SLOT_WAIT_SECONDS: "300" });
  await until(() => /lock .* is held by/.test(waiter.stderr), `the run to report the held lock: ${waiter.stderr}`);
  fs.rmSync(path.join(fixture.stateDir, "lock"), { recursive: true, force: true });
  const [code] = await waiter.exited;
  assert.equal(code, 0, waiter.stderr);
  assert.equal(waiter.stdout, "RAN\n");
});

// Review round 2, blocker 1: start times were compared as ps lstart strings, which follow the reader's locale and zone. A
// lease, lock or queue ticket taken in a Korean terminal looked recycled to an en_US agent shell (and the reverse), so a
// second run drove the same simulator. Real processes on both sides, each with its own LANG, LC_ALL and TZ.
const KOREAN = { LANG: "ko_KR.UTF-8", LC_ALL: "ko_KR.UTF-8", TZ: "Asia/Seoul" };
const ENGLISH = { LANG: "en_US.UTF-8", LC_ALL: "en_US.UTF-8", TZ: "UTC" };
const LOCALE_PAIRS = [["Korean holder, English checker", KOREAN, ENGLISH], ["English holder, Korean checker", ENGLISH, KOREAN]];
function rawStart(pid, env) { return execFileSync("/bin/ps", ["-o", "lstart=", "-p", String(pid)], { encoding: "utf8", env: { ...process.env, ...env } }).trim(); }
test("the two locales print one process's ps start time differently, so the cases below are not vacuous", () => {
  assert.notEqual(rawStart(process.pid, KOREAN), rawStart(process.pid, ENGLISH));
});

function startDetached(fixture, args, extraEnv) {
  const child = spawn("bash", [fixture.script, ...args], { env: envFor(fixture, extraEnv), stdio: ["ignore", "pipe", "pipe"], detached: true });
  fixture.adopt(child.pid);
  const proc = { child, stdout: "", stderr: "", exited: once(child, "exit") };
  child.stdout.on("data", (chunk) => { proc.stdout += chunk; });
  child.stderr.on("data", (chunk) => { proc.stderr += chunk; });
  return proc;
}

for (const [name, holderEnv, checkerEnv] of LOCALE_PAIRS) {
  test(`a live run's lease holds across locales and time zones (${name})`, async (t) => {
    const fixture = makeFixture(t);
    const holder = startDetached(fixture, ["run", "--", "sleep", "60"], { ...holderEnv, FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID });
    await until(() => fs.existsSync(path.join(fixture.stateDir, "slot-1", "owner")), `the holder to lease: ${holder.stderr}`);
    const env = { ...checkerEnv, FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID };
    const second = run(fixture, ["run", "--no-wait", "--", "echo", "RAN"], env);
    assert.equal(second.status, 2, second.stdout + second.stderr);
    assert.match(second.stderr, new RegExp(`build-slot: simulator ${UDID} is already leased by slot 1 \\(pid ${holder.child.pid}`));
    assert.equal(second.stdout, "", "a second run drove the leased simulator");
    const acquired = run(fixture, ["acquire", "--simulator", UDID], env);
    assert.equal(acquired.status, 2, acquired.stdout + acquired.stderr);
    assert.equal(readField(fixture, 1, "owner"), String(holder.child.pid), "the live lease was reclaimed");
  });

  test(`a live lock holder is not reaped across locales and time zones (${name})`, async (t) => {
    const fixture = makeFixture(t);
    const mark = path.join(fixture.root, "holding-lock");
    // A real acquire holds the lock while it lists simulators; the fake simctl list then hangs, so the lock stays held.
    const holder = startDetached(fixture, ["acquire"], { ...holderEnv, FAKE_SIMCTL_JSON: fixture.simctl, FAKE_SIMCTL_HANG_MARK: mark });
    await until(() => fs.existsSync(mark), `the holder to take the lock: ${holder.stderr}`);
    const lock = path.join(fixture.stateDir, "lock");
    assert.equal(fs.readFileSync(path.join(lock, "holder"), "utf8").trim(), String(holder.child.pid));
    const result = run(fixture, ["acquire", "--simulator", UDID], { ...checkerEnv, FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_LOCK_TIMEOUT_SECONDS: "3" });
    assert.equal(result.status, 2, result.stdout + result.stderr);
    assert.match(result.stderr, new RegExp(`build-slot: lock .*/lock is held by ${holder.child.pid} `));
    assert.equal(fs.readFileSync(path.join(lock, "holder"), "utf8").trim(), String(holder.child.pid), "the live holder's lock was reaped");
  });

  test(`a live waiter's queue ticket holds across locales and time zones (${name})`, async (t) => {
    const fixture = makeFixture(t);
    // The waiter waits for a slotless xcodebuild only it can see (FAKE_PS_OUTPUT), so the simulator has no lease and the
    // checker's acquire reaches the queue: only the waiter's ticket stands between it and the simulator.
    const waiter = startWaiter(fixture, ["run", "--", "echo", "RAN"], { ...holderEnv, FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID,
      BUILD_SLOT_WAIT_POLL_SECONDS: "0.2", FAKE_PS_OUTPUT: `4242 xcodebuild test -destination platform=iOS Simulator,id=${UDID}` });
    await until(() => /waiting for simulator/.test(waiter.stderr), `the waiter to queue: ${waiter.stderr}`);
    const ticket = () => fs.readdirSync(path.join(fixture.stateDir, "queue")).filter((name) => name.endsWith(`.${waiter.child.pid}`));
    assert.equal(ticket().length, 1, "the waiter holds no queue ticket");
    const refused = run(fixture, ["acquire", "--simulator", UDID], { ...checkerEnv, FAKE_SIMCTL_JSON: fixture.simctl });
    assert.equal(refused.status, 2, refused.stdout + refused.stderr);
    assert.match(refused.stderr, new RegExp(`build-slot: simulator ${UDID} is already promised to pid ${waiter.child.pid}, which has waited for it longer\\. Fix: `));
    assert.equal(ticket().length, 1, "the live waiter's ticket was dropped");
    assert.ok(slotStates(fixture).every((slot) => slot.state === "free"), "the checker leased the simulator promised to the waiter");
  });
}

test("a lease stays held when ps cannot read its owner's start time", async (t) => {
  const fixture = makeFixture(t);
  const holder = startDetached(fixture, ["run", "--", "sleep", "60"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID });
  await until(() => fs.existsSync(path.join(fixture.stateDir, "slot-1", "owner")), `the holder to lease: ${holder.stderr}`);
  const second = run(fixture, ["run", "--no-wait", "--", "echo", "RAN"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID, FAKE_PS_LSTART_FAIL: "1" });
  assert.equal(second.status, 2, second.stdout + second.stderr);
  assert.match(second.stderr, new RegExp(`simulator ${UDID} is already leased by slot 1`));
  assert.equal(second.stdout, "");
});

// Review round 2, should-fix 3: run checked PARENTODO_SIMULATOR_ID only, so a -destination naming another device went through.
test("on the M4, run refuses a command whose -destination names a simulator other than the Duo, before it leases or runs", (t) => {
  const { fixture, env } = m4Fixture(t);
  linkBody(path.join(fixture.binDir, "xcodebuild"), '#!/bin/bash\necho "XCODEBUILD RAN $*"\n');
  const refused = run(fixture, ["run", "--", "xcodebuild", "test", "-scheme", "Parentodo", "-destination", `platform=iOS Simulator,id=${TWELVE}`], { ...env, PARENTODO_SIMULATOR_ID: DUO });
  assert.equal(refused.status, 2, refused.stdout + refused.stderr);
  assert.match(refused.stderr, new RegExp(`build-slot run: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${TWELVE} is iPhone 12\\. Fix: pass -destination 'platform=iOS Simulator,id=${DUO}' \\(the iPhone Duo\\) to the command`));
  assert.equal(refused.stdout, "", "xcodebuild ran on the iPhone 12");
  assert.ok(slotStates(fixture).every((slot) => slot.state === "free"), "a refused run leased a slot");
  const allowed = run(fixture, ["run", "--", "xcodebuild", "test", "-destination", `platform=iOS Simulator,id=${DUO}`], { ...env, PARENTODO_SIMULATOR_ID: DUO });
  assert.equal(allowed.status, 0, allowed.stderr);
  assert.match(allowed.stdout, /XCODEBUILD RAN test -destination/);
});


// Double lease, cause A: a lease in a slot above the caller's slot count was invisible, so a caller with a smaller count
// (an explicit --slots 3, or local-build.sh run directly) leased a simulator slot 3 held.
test("a live lease in a slot above the caller's slot count still holds its simulator and offset", (t) => {
  const fixture = makeFixture(t);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl };
  const held = parseAssignments(run(fixture, ["acquire", "--slots", "3"], env).stdout);
  fs.renameSync(path.join(fixture.stateDir, "slot-1"), path.join(fixture.stateDir, "slot-3"));
  const two = env;
  const named = run(fixture, ["acquire", "--simulator", held.PARENTODO_SIMULATOR_ID], two);
  assert.equal(named.status, 2, named.stdout + named.stderr);
  assert.match(named.stderr, new RegExp(`simulator ${held.PARENTODO_SIMULATOR_ID} is already leased by slot 3 \\(pid ${process.pid}`));
  const other = run(fixture, ["acquire"], two);
  assert.equal(other.status, 0, other.stderr);
  const lease = parseAssignments(other.stdout);
  assert.notEqual(lease.PARENTODO_SIMULATOR_ID, held.PARENTODO_SIMULATOR_ID, "a second lease took the simulator slot 3 holds");
  assert.notEqual(lease.PARENTODO_EMULATOR_PORT_OFFSET, held.PARENTODO_EMULATOR_PORT_OFFSET, "a second lease took the port offset slot 3 holds");
  assert.deepEqual(slotStates(fixture).filter((slot) => slot.state === "leased").map((slot) => slot.index), [1, 3]);
});

// Double lease, cause B: the lease named only the build-slot process, so a SIGKILL to it alone (which skips every trap)
// freed the simulator while the command it started still used it.
test("a run killed alone keeps its simulator leased until its command ends", async (t) => {
  const fixture = makeFixture(t);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID };
  const first = startDetached(fixture, ["run", "--", "sleep", "60"], env);
  let command = "";
  await until(() => (command = spawnSync("/usr/bin/pgrep", ["-x", "-P", String(first.child.pid), "sleep"], { encoding: "utf8" }).stdout.trim()) !== "", `the first run to start its command: ${first.stderr}`);
  first.child.kill("SIGKILL");
  await first.exited;
  assertAlivePid(command);
  const refused = run(fixture, ["run", "--no-wait", "--", "echo", "RAN"], env);
  assert.equal(refused.status, 2, refused.stdout + refused.stderr);
  assert.match(refused.stderr, new RegExp(`simulator ${UDID} is already leased by slot 1 \\(pid \\d+, repo .*, command pid ${command}, held for`));
  assert.equal(refused.stdout, "", "a second run drove the simulator the orphaned command still uses");
  process.kill(Number(command), "SIGKILL");
  await until(() => { try { process.kill(Number(command), 0); return false; } catch { return true; } }, "the orphaned command to exit");
  const after = run(fixture, ["run", "--no-wait", "--", "echo", "RAN"], env);
  assert.equal(after.status, 0, after.stderr);
  assert.equal(after.stdout, "RAN\n");
});

// Double lease, cause R: a run released its slot number at exit even when another run held that slot by then.
test("a run whose slot another run now holds leaves that lease and its DerivedData when it ends", async (t) => {
  const fixture = makeFixture(t);
  const first = startDetached(fixture, ["run", "--", "sleep", "60"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID });
  let command = "";
  await until(() => (command = spawnSync("/usr/bin/pgrep", ["-x", "-P", String(first.child.pid), "sleep"], { encoding: "utf8" }).stdout.trim()) !== "", `the first run to start its command: ${first.stderr}`);
  const other = spawn("sleep", ["60"], { stdio: "ignore", detached: true });
  fixture.adopt(other.pid);
  const derived = derivedPath(fixture, 2);
  fs.mkdirSync(derived, { recursive: true });
  fs.rmSync(path.join(fixture.stateDir, "slot-1"), { recursive: true });
  writeSlot(fixture, 1, { owner: other.pid, owner_start: lockStart(other.pid), owner_parent: "", owner_parent_start: "", repo: fixture.repo,
    offset: 10, simulator: UDID, derived_data: derived, acquired_at: Math.floor(Date.now() / 1000) });
  process.kill(Number(command), "SIGTERM");
  await first.exited;
  assert.ok(fs.existsSync(path.join(fixture.stateDir, "slot-1")), "the ending run deleted the lease another run holds");
  assert.equal(readField(fixture, 1, "owner"), String(other.pid));
  assert.ok(fs.existsSync(derived), "the ending run deleted the DerivedData of another run's lease");
  assert.match(first.stderr, new RegExp(`left slot 1 leased: it belongs to pid ${other.pid} \\(repo .*\\), not to this run`));
});

test("release --slot from a shell that does not hold the lease leaves it and says why (exit 5)", async (t) => {
  const fixture = makeFixture(t);
  const lane = startLane(fixture, 300, { FAKE_SIMCTL_JSON: fixture.simctl });
  await lane.ready;
  const refused = run(fixture, ["release", "--slot", "1"]);
  assert.equal(refused.status, 5, refused.stdout + refused.stderr);
  assert.match(refused.stderr, /left slot 1 leased: it belongs to pid \d+ \(repo .*\), not to this shell/);
  assert.equal(slotStates(fixture)[0].state, "leased", "release --slot freed a lease another shell holds");
});

// The replay pass (lib/replay-pass.sh) leases its second simulator from the local-build shell in a command substitution
// and releases it with --slot from that shell.
test("a shell that acquired in a command substitution releases its lease with --slot", (t) => {
  const fixture = makeFixture(t);
  const script = shq(fixture.script);
  const lease = `lease_it() { lease="$(${script} acquire --simulator ${UDID} 2>/dev/null)"; slot="$(printf '%s\\n' "$lease" | sed -n 's/^BUILD_SLOT=//p')"; }`;
  const result = spawnSync("bash", ["-c", `${lease}; lease_it; [ -n "$slot" ] || exit 3; ${script} release --slot "$slot" --keep-derived-data >/dev/null || exit 4; [ ! -d ${shq(fixture.stateDir)}/slot-$slot ] || exit 5`],
    { encoding: "utf8", env: envFor(fixture, { FAKE_SIMCTL_JSON: fixture.simctl }) });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

// Double lease, H2: cmd_acquire runs in a command substitution, where set -e is off, so a failed lease write went on to
// run the command with no lease on disk.
test("run exits 2 without running its command when the lease cannot be written", (t) => {
  const fixture = makeFixture(t);
  linkBody(path.join(fixture.binDir, "mv"), '#!/bin/bash\ncase "$*" in *"/.slot-"*) exit 1 ;; esac\nexec /bin/mv "$@"\n');
  const result = run(fixture, ["run", "--", "echo", "RAN"], { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_SIMULATOR_ID: UDID });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.equal(result.stdout, "", "the command ran with no lease on disk");
  assert.match(result.stderr, /could not write the lease for slot 1/);
});

// Lead request (ledger 2026-11-27): the M4 reached load average 86 under 5 concurrent xcodebuild. The slot count caps
// live leases machine-wide, a run past it waits for a slot, and an environment value alone never raises it above 2.
function holdSlots(fixture, slots) {
  slots.forEach((slot, i) => writeSlot(fixture, slot, { owner: process.pid, offset: 10 * (i + 1),
    simulator: `cccccccc-0000-0000-0000-00000000000${i}`, repo: fixture.repo, derived_data: derivedPath(fixture, slot), acquired_at: 1 }));
}

// Stops at the message or at the waiter's exit, so a run that never waits fails at once instead of at until's limit.
async function untilWaiting(waiter, pattern) {
  let done = false;
  waiter.exited.then(() => { done = true; });
  await until(() => pattern.test(waiter.stderr) || done, `the run to wait: ${waiter.stderr}`);
  assert.match(waiter.stderr, pattern);
}

test("run waits for a build slot while every slot is leased, names the holders, and runs once one frees", async (t) => {
  const fixture = makeFixture(t);
  holdSlots(fixture, [1, 2]);
  const waiter = startWaiter(fixture, ["run", "--", "printenv", "BUILD_SLOT"], { FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_WAIT_POLL_SECONDS: "1", BUILD_SLOT_WAIT_SECONDS: "600" });
  await untilWaiting(waiter, /waiting for a build slot/);
  assert.match(waiter.stderr, new RegExp(`all 2 build slots are leased \\(slot 1 \\(pid ${process.pid}, .*slot 2 \\(pid ${process.pid}`));
  assert.doesNotMatch(waiter.stderr, /capped/);
  assert.equal(waiter.stdout, "", "the waiting run started its command");
  fs.rmSync(path.join(fixture.stateDir, "slot-2"), { recursive: true, force: true });
  const [code] = await waiter.exited;
  assert.equal(code, 0, waiter.stderr);
  assert.equal(waiter.stdout, "2\n");
});

test("a run waiting for a build slot gives up at BUILD_SLOT_WAIT_SECONDS naming the holders; --no-wait and acquire refuse at once", (t) => {
  const fixture = makeFixture(t);
  holdSlots(fixture, [1, 2]);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_WAIT_POLL_SECONDS: "1", BUILD_SLOT_WAIT_SECONDS: "3" };
  const timed = run(fixture, ["run", "--", "echo", "RAN"], env);
  assert.equal(timed.status, 2, timed.stderr);
  assert.match(timed.stderr, /waiting for a build slot/);
  assert.match(timed.stderr, new RegExp(`build-slot: gave up after \\d+s waiting for a build slot, all 2 are leased \\(slot 1 \\(pid ${process.pid}, .*slot 2 \\(pid ${process.pid}.*Fix: `));
  assert.equal(timed.stdout, "");
  for (const args of [["run", "--no-wait", "--", "echo", "RAN"], ["acquire"]]) {
    const refused = run(fixture, args, env);
    assert.equal(refused.status, 2, refused.stderr);
    assert.match(refused.stderr, /no free build slot, all 2 are leased/);
    assert.doesNotMatch(refused.stderr, /waiting for a build slot/);
    assert.equal(refused.stdout, "");
  }
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-3")), false);
});

test("live leases in slots 3 to 5 fill the default count: the count caps live leases, not slot numbers", (t) => {
  const fixture = makeFixture(t);
  holdSlots(fixture, [3, 4, 5]);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl, BUILD_SLOT_WAIT_POLL_SECONDS: "1", BUILD_SLOT_WAIT_SECONDS: "3" };
  const acquired = run(fixture, ["acquire"], env);
  assert.equal(acquired.status, 2, acquired.stdout + acquired.stderr);
  assert.match(acquired.stderr, /no free build slot, all 2 are leased/);
  const waited = run(fixture, ["run", "--", "echo", "RAN"], env);
  assert.equal(waited.status, 2, waited.stdout + waited.stderr);
  assert.match(waited.stderr, /waiting for a build slot/);
  assert.equal(waited.stdout, "", "a run past the cap ran its command");
  assert.equal(fs.existsSync(path.join(fixture.stateDir, "slot-1")), false, "a lease past the cap was written");
});

test("PARENTODO_BUILD_SLOTS=5 alone does not raise the cap above 2; the --slots flag does, on acquire and run", (t) => {
  const fixture = makeFixture(t);
  holdSlots(fixture, [1, 2]);
  const env = { FAKE_SIMCTL_JSON: fixture.simctl, PARENTODO_BUILD_SLOTS: "5", BUILD_SLOT_WAIT_POLL_SECONDS: "1", BUILD_SLOT_WAIT_SECONDS: "3" };
  const capNote = /PARENTODO_BUILD_SLOTS=5 is capped at 2 .*--slots/;
  const acquired = run(fixture, ["acquire"], env);
  assert.equal(acquired.status, 2, acquired.stdout + acquired.stderr);
  assert.match(acquired.stderr, capNote);
  assert.match(acquired.stderr, /no free build slot, all 2 are leased/);
  const waited = run(fixture, ["run", "--", "echo", "RAN"], env);
  assert.equal(waited.status, 2, waited.stdout + waited.stderr);
  assert.match(waited.stderr, capNote);
  assert.match(waited.stderr, /waiting for a build slot/);
  assert.equal(waited.stdout, "");
  const flagged = run(fixture, ["acquire", "--slots", "3"], env);
  assert.equal(flagged.status, 0, flagged.stderr);
  assert.equal(parseAssignments(flagged.stdout).BUILD_SLOT, "3");
  assert.doesNotMatch(flagged.stderr, /capped/);
  const ran = run(fixture, ["run", "--slots", "4", "--", "printenv", "BUILD_SLOT"], env);
  assert.equal(ran.status, 0, ran.stderr);
  assert.equal(ran.stdout, "4\n");
});

// Pre-review attack: a run --ui that waited for a build slot held the machine UI-run ticket meanwhile, so a slot holder's
// own UI step (ui_test_lock_acquire in xcodebuild-test.sh) found the UI cap full and could wait on it in turn.
test("run --ui with every build slot leased refuses at once and holds no UI-run ticket, so a slot holder's UI step gets the UI slot", async (t) => {
  const fixture = makeFixture(t);
  holdSlots(fixture, [1, 2]);
  const ui = { PARENTODO_UI_TEST_MAX_CONCURRENT: "1" };
  const refused = startUiRun(fixture, "echo RAN", { ...ui, BUILD_SLOT_WAIT_SECONDS: "120", BUILD_SLOT_WAIT_POLL_SECONDS: "1" });
  let exited = false;
  refused.exited.then(() => { exited = true; });
  await until(() => exited || /waiting for a build slot/.test(refused.stderr), `run --ui to refuse or wait: ${refused.stderr}`);

  const lib = path.join(path.dirname(fixture.script), "lib", "ui-test-lock.sh");
  const step = spawnSync("bash", ["-c", `source ${shq(lib)}; ui_test_lock_acquire ${UDID} holder && echo GOT`],
    { encoding: "utf8", env: envFor(fixture, { ...ui, PARENTODO_UI_TEST_WAIT_SECONDS: "2" }) });
  assert.equal(step.status, 0, `a slot holder's UI step was refused the UI slot: ${step.stderr}`);
  assert.match(step.stdout, /GOT/);

  const [code] = await refused.exited;
  assert.equal(code, 2, refused.stderr);
  assert.match(refused.stderr, /no free build slot, all 2 are leased/);
  assert.doesNotMatch(refused.stderr, /waiting for a build slot/);
  assert.equal(refused.stdout, "", "the refused run --ui ran its command");
  assert.deepEqual(uiRecords(fixture).filter((name) => name.startsWith("parentodo-ui-run-")), [], "the refused run --ui left a UI-run ticket");
});

test("run --ui still waits for its simulator while another live lane leases it", async (t) => {
  const fixture = makeFixture(t);
  const lane = startLane(fixture, 300, { FAKE_SIMCTL_JSON: fixture.simctl });
  await lane.ready;
  const sim = readField(fixture, 1, "simulator");
  const waiter = startUiRun(fixture, "echo RAN", { PARENTODO_SIMULATOR_ID: sim, BUILD_SLOT_WAIT_SECONDS: "600", BUILD_SLOT_WAIT_POLL_SECONDS: "0.2" });
  await untilWaiting(waiter, /waiting for simulator/);
  assert.equal(waiter.stdout, "", "the waiting run --ui started its command");
  stopLane(lane);
  const [code] = await waiter.exited;
  assert.equal(code, 0, waiter.stderr);
  assert.equal(waiter.stdout, "RAN\n");
});
