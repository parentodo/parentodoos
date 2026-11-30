"use strict";
// run-rules-suite.sh used the fixed offset 300, so two lanes' merge gates that ran the rules suite at once bound the same
// ports and one failed. Each run now leases an offset through lib/emulator-lease.sh, the lease the functions emulator
// suites take; these cases run it with a fake firebase that holds the "ports" until the case releases it.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawn, spawnSync } = require("node:child_process");

const REPO = path.resolve(__dirname, "../..");
const SCRIPT = "scripts/verify/run-rules-suite.sh";
const LEASE_LIB = "scripts/verify/lib/emulator-lease.sh";
const read = (file) => fs.readFileSync(path.join(REPO, file), "utf8");

const FAKE_FIREBASE = [
  "#!/bin/bash",
  'cfg=""; while [ $# -gt 0 ]; do [ "$1" = --config ] && cfg="$2"; shift; done',
  "port=\"$(node -e 'console.log(JSON.parse(require(\"fs\").readFileSync(process.argv[1])).emulators.auth.port)' \"$cfg\")\"",
  'echo "fake firebase started on auth port $port" >&2',
  'while [ ! -e "$RULES_TEST_ROOT/release-$RUN_TAG" ]; do sleep 0.1; done',
  "",
].join("\n");

const FAKE_LSOF = [
  "#!/bin/bash",
  'for p in $FAKE_LISTENING; do [[ " $* " == *"TCP:$p "* ]] && { echo 4242; exit 0; }; done',
  "exit 1",
  "",
].join("\n");

// Written once per file run: macOS checks each new executable the first time it runs (see build-slot.test.js).
const BIN = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-rules-lease-bin-"));
process.on("exit", () => fs.rmSync(BIN, { recursive: true, force: true }));
fs.writeFileSync(path.join(BIN, "firebase"), FAKE_FIREBASE, { mode: 0o755 });
fs.writeFileSync(path.join(BIN, "lsof"), FAKE_LSOF, { mode: 0o755 });
// A loaded machine: every node and perl start costs a second before it runs.
const SLOW_BIN = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-rules-slow-bin-"));
process.on("exit", () => fs.rmSync(SLOW_BIN, { recursive: true, force: true }));
const PERL = spawnSync("/bin/bash", ["-c", "command -v perl"], { encoding: "utf8" }).stdout.trim();
for (const [name, real] of [["node", process.execPath], ["perl", PERL]]) {
  fs.writeFileSync(path.join(SLOW_BIN, name), "#!/bin/bash\nsleep 1\nexec " + JSON.stringify(real) + ' "$@"\n', { mode: 0o755 });
}
const SLOW_PATH = SLOW_BIN + ":" + BIN + ":" + process.env.PATH;

function harness(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-rules-lease-"));
  const repo = path.join(root, "repo");
  fs.mkdirSync(path.join(repo, "scripts/verify"), { recursive: true });
  fs.mkdirSync(path.join(repo, "scripts/verify/lib"));
  for (const file of [SCRIPT, LEASE_LIB]) fs.copyFileSync(path.join(REPO, file), path.join(repo, file));
  fs.copyFileSync(path.join(REPO, "firebase.rules-test.json"), path.join(repo, "firebase.rules-test.json"));
  const children = [];
  t.after(() => {
    for (const child of children) { try { process.kill(-child.pid, "SIGKILL"); } catch {} }
    fs.rmSync(root, { recursive: true, force: true });
  });
  function run(tag, args = [], env = {}) {
    const child = spawn("bash", [path.join(repo, SCRIPT), ...args], {
      detached: true,
      env: sealedEnv({ PATH: BIN + ":" + process.env.PATH, RUN_TAG: tag, RULES_TEST_ROOT: root,
        PARENTODO_EMULATOR_LEASE_DIR: root, PARENTODO_EMULATOR_LEASE_POLL_SECONDS: "0.2", FAKE_LISTENING: "", ...env }),
    });
    children.push(child);
    let stderr = "";
    const waiters = [];
    const settle = () => { for (const w of waiters.splice(0)) if (!w(stderr)) waiters.push(w); };
    child.stderr.on("data", (chunk) => { stderr += chunk; settle(); });
    // Bounded, so a run that never ends (one that ignores the lease and waits on its fake firebase) fails the case.
    const exited = Promise.race([
      new Promise((resolve) => child.on("close", (code) => resolve({ code, stderr }))),
      new Promise((resolve, reject) => setTimeout(() => reject(new Error("run " + tag + " did not end within 300 s: " + stderr)), 300000).unref()),
    ]);
    // Resolves with the first match of pattern in the run's stderr; rejects when the run ends without one.
    const waitFor = (pattern) => Promise.race([
      new Promise((resolve) => { waiters.push((text) => { const m = pattern.exec(text); if (m) resolve(m); return Boolean(m); }); settle(); }),
      exited.then(({ stderr: text }) => { const m = pattern.exec(text); if (m) return m; throw new Error("run " + tag + " ended without " + pattern + ": " + text); }),
    ]);
    const started = async () => Number((await waitFor(/fake firebase started on auth port (\d+)/))[1]);
    const kill = () => { try { process.kill(-child.pid, "SIGKILL"); } catch {} return exited; };
    return { exited, waitFor, started, kill };
  }
  const release = (tag) => fs.writeFileSync(path.join(root, "release-" + tag), "");
  // Holds an offset's lease the way run-functions-emulator-suite.sh takes it, until the case ends.
  async function holdAsFunctionsSuite(offset) {
    const child = spawn("bash", ["-c", '. "$1"; emulator_lease_take "$2" "functions emulator suite" && echo held >&2 && exec sleep 600', "-", path.join(repo, LEASE_LIB), String(offset)], {
      detached: true,
      env: sealedEnv({ PARENTODO_EMULATOR_LEASE_DIR: root }),
    });
    children.push(child);
    await new Promise((resolve, reject) => {
      child.stderr.on("data", (chunk) => String(chunk).includes("held") && resolve());
      child.on("close", (code) => reject(new Error("the functions suite lease holder exited " + code)));
    });
  }
  return { run, release, holdAsFunctionsSuite };
}

const AUTH = 9099;

test("a lone run takes offset 300", async (t) => {
  const h = harness(t);
  const a = h.run("a");
  assert.equal(await a.started(), AUTH + 300);
  h.release("a");
  assert.equal((await a.exited).code, 0);
});

test("two runs at once take different offsets, and a lease ends when its emulators exit", async (t) => {
  const h = harness(t);
  const a = h.run("a");
  assert.equal(await a.started(), AUTH + 300);
  const b = h.run("b");
  assert.equal(await b.started(), AUTH + 310, "the second run must not reuse the first run's ports");
  h.release("a");
  assert.equal((await a.exited).code, 0);
  const c = h.run("c");
  assert.equal(await c.started(), AUTH + 300);
  h.release("b");
  h.release("c");
  assert.equal((await b.exited).code, 0);
  assert.equal((await c.exited).code, 0);
});

test("a run skips an offset whose ports a run without a lease already holds", async (t) => {
  const h = harness(t);
  const a = h.run("a", [], { FAKE_LISTENING: String(8080 + 300) });
  assert.equal(await a.started(), AUTH + 310);
  h.release("a");
  assert.equal((await a.exited).code, 0);
});

test("a run passes over an offset a functions emulator suite holds: one lease for every emulator suite", async (t) => {
  const h = harness(t);
  await h.holdAsFunctionsSuite(300);
  const a = h.run("a");
  assert.equal(await a.started(), AUTH + 310);
  h.release("a");
  assert.equal((await a.exited).code, 0);
});

async function holdEveryOffset(h) {
  const offsets = read(SCRIPT).match(/^RULES_OFFSETS=\(([\d ]+)\)$/m)[1].split(" ").map(Number);
  for (const offset of offsets) await h.holdAsFunctionsSuite(offset);
}

// The budget is far past any pass, so the progress line comes however slow the machine is; the case then kills the run.
async function waitsAndReports(t, env) {
  const h = harness(t);
  await holdEveryOffset(h);
  const waiter = h.run("a", [], { ...env, PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "18000" });
  await waiter.waitFor(/every offset \([\d ]+\) is leased or in use; waited \d+s of 18000s/);
  const { stderr } = await waiter.kill();
  assert.doesNotMatch(stderr, /fake firebase started|gave up/);
}

test("a run waits while every offset is leased, reports its wait, and never starts firebase", (t) => waitsAndReports(t, {}));

test("on a loaded machine a run waits while every offset is leased, reports its wait, and never starts firebase", (t) => waitsAndReports(t, { PATH: SLOW_PATH }));

test("with a wait of 0 a run gives up after one pass over leased offsets, however slow the machine", async (t) => {
  const h = harness(t);
  await holdEveryOffset(h);
  const refused = await h.run("a", [], { PATH: SLOW_PATH, PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "0" }).exited;
  assert.equal(refused.code, 2, refused.stderr);
  assert.match(refused.stderr, /gave up after 0s: every rules suite offset \([\d ]+\) is leased or its ports are in use/);
  assert.doesNotMatch(refused.stderr, /fake firebase started/);
});

test("with no lsof on PATH a run refuses at once and says why", async (t) => {
  const h = harness(t);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-rules-no-lsof-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  for (const name of ["bash", "dirname", "mktemp", "rm", "perl", "sleep", "sed", "ps", "cat", "env"]) {
    fs.symlinkSync(spawnSync("/bin/bash", ["-c", 'command -v "$1"', "-", name], { encoding: "utf8" }).stdout.trim(), path.join(bin, name));
  }
  fs.symlinkSync(process.execPath, path.join(bin, "node"));
  fs.symlinkSync(path.join(BIN, "firebase"), path.join(bin, "firebase"));
  const refused = await h.run("a", [], { PATH: bin, PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "3" }).exited;
  assert.equal(refused.code, 2, refused.stderr);
  assert.match(refused.stderr, /\[firestore rules suite\] cannot lease a port offset: lsof is not on PATH/);
  assert.doesNotMatch(refused.stderr, /is leased or in use/);
  assert.doesNotMatch(refused.stderr, /fake firebase started/);
});

test("--port-offset leases that offset alone: it waits for the holder and gives up at its limit", async (t) => {
  const h = harness(t);
  const a = h.run("a");
  assert.equal(await a.started(), AUTH + 300);
  const refused = await h.run("b", ["--port-offset", "300"], { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "1" }).exited;
  assert.equal(refused.code, 2);
  assert.match(refused.stderr, /\[firestore rules suite\] gave up after 1s waiting for the emulator lease .*parentodo-emu-offset-300\.lock/);
  assert.doesNotMatch(refused.stderr, /fake firebase started/);
  const waiter = h.run("c", ["--port-offset", "300"]);
  await waiter.waitFor(/waiting for the emulator lease .*parentodo-emu-offset-300\.lock, held by pid \d+ \(firestore rules suite/);
  h.release("a");
  assert.equal(await waiter.started(), AUTH + 300);
  h.release("c");
  assert.equal((await waiter.exited).code, 0);
});

// Every offset a run may lease must stay off the ports of every emulator set that can run beside it: the build-slot
// offsets local-build leases, the default suite, the lifecycle suite (420), the functions emulator suite (450, with the
// hub, logging, eventarc and tasks ports it fills in), ports Node fetch refuses, and each other.
test("the rules suite offsets meet no other emulator set and no other rules offset", () => {
  const table = spawnSync("bash", ["-c", 'source scripts/dev/emulator-ports.sh; echo "${EMU_PORT_BASES[*]}"; echo "${EMU_DEFAULT_PORTS[*]} ${EMU_BAD_PORTS[*]}"; echo "$EMU_OFFSET_MIN $EMU_OFFSET_MAX $EMU_OFFSET_STEP"'], { cwd: REPO, encoding: "utf8" });
  assert.equal(table.status, 0, table.stderr);
  const [bases, fixed, range] = table.stdout.trim().split("\n").map((line) => line.split(" ").map(Number));
  const config = JSON.parse(read("firebase.rules-test.json")).emulators;
  const own = Object.values(config).filter((v) => typeof v?.port === "number").map((v) => v.port);
  const suite = (offset, extra) => [...own, ...extra].map((port) => port + offset);
  const taken = new Map(fixed.map((port) => [port, "a Firebase default or a port Node fetch refuses"]));
  for (let offset = range[0]; offset <= range[1]; offset += range[2]) for (const base of bases) taken.set(base + offset, "build-slot offset " + offset);
  const lifecycle = Number(read("scripts/verify/run-lifecycle-equivalence.sh").match(/^OFFSET=(\d+)$/m)[1]);
  for (const port of suite(lifecycle, [4400, 4500])) taken.set(port, "the lifecycle suite at " + lifecycle);
  for (const offset of [0, 450]) for (const port of suite(offset, [4400, 4500, 9299, 9499])) taken.set(port, "the functions emulator suite at " + offset);
  const offsets = read(SCRIPT).match(/^RULES_OFFSETS=\(([\d ]+)\)$/m)[1].split(" ").map(Number);
  assert.equal(offsets[0], 300);
  const clashes = [];
  for (const offset of offsets) {
    for (const port of suite(offset, [4400, 4500])) {
      if (taken.has(port)) clashes.push(offset + ": " + port + " (" + taken.get(port) + ")");
    }
    for (const port of suite(offset, [4400, 4500])) taken.set(port, "rules offset " + offset);
  }
  assert.deepEqual(clashes, []);
});
