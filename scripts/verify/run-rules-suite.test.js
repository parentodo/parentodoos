"use strict";
// run-rules-suite.sh used the fixed offset 300, so two lanes' merge gates that ran the rules suite at once bound the same
// ports and one failed. Each run now leases an offset; these cases run it with a fake firebase that holds the "ports"
// until the case releases it.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");

const REPO = path.resolve(__dirname, "../..");
const SCRIPT = "scripts/verify/run-rules-suite.sh";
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

function harness(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-rules-lease-"));
  const repo = path.join(root, "repo");
  fs.mkdirSync(path.join(repo, "scripts/verify"), { recursive: true });
  fs.copyFileSync(path.join(REPO, SCRIPT), path.join(repo, SCRIPT));
  fs.copyFileSync(path.join(REPO, "firebase.rules-test.json"), path.join(repo, "firebase.rules-test.json"));
  const children = [];
  t.after(() => {
    for (const child of children) { try { process.kill(-child.pid, "SIGKILL"); } catch {} }
    fs.rmSync(root, { recursive: true, force: true });
  });
  function run(tag, args = [], env = {}) {
    const child = spawn("bash", [path.join(repo, SCRIPT), ...args], {
      detached: true,
      env: { ...process.env, PATH: BIN + ":" + process.env.PATH, RUN_TAG: tag, RULES_TEST_ROOT: root,
        PARENTODO_RULES_LEASE_DIR: root, PARENTODO_RULES_LEASE_POLL_SECONDS: "0.2", FAKE_LISTENING: "", ...env },
    });
    children.push(child);
    let stderr = "";
    const waiters = [];
    const settle = () => { for (const w of waiters.splice(0)) if (!w(stderr)) waiters.push(w); };
    child.stderr.on("data", (chunk) => { stderr += chunk; settle(); });
    // Bounded, so a run that never ends (one that ignores the lease and waits on its fake firebase) fails the case.
    const exited = Promise.race([
      new Promise((resolve) => child.on("close", (code) => resolve({ code, stderr }))),
      new Promise((resolve, reject) => setTimeout(() => reject(new Error("run " + tag + " did not end within 30 s: " + stderr)), 30000).unref()),
    ]);
    // Resolves with the first match of pattern in the run's stderr; rejects when the run ends without one.
    const waitFor = (pattern) => Promise.race([
      new Promise((resolve) => { waiters.push((text) => { const m = pattern.exec(text); if (m) resolve(m); return Boolean(m); }); settle(); }),
      exited.then(({ stderr: text }) => { const m = pattern.exec(text); if (m) return m; throw new Error("run " + tag + " ended without " + pattern + ": " + text); }),
    ]);
    const started = async () => Number((await waitFor(/fake firebase started on auth port (\d+)/))[1]);
    return { exited, waitFor, started };
  }
  const release = (tag) => fs.writeFileSync(path.join(root, "release-" + tag), "");
  return { run, release };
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

test("--port-offset leases that offset alone: it waits for the holder and gives up at its limit", async (t) => {
  const h = harness(t);
  const a = h.run("a");
  assert.equal(await a.started(), AUTH + 300);
  const refused = await h.run("b", ["--port-offset", "300"], { PARENTODO_RULES_LEASE_WAIT_SECONDS: "1" }).exited;
  assert.equal(refused.code, 2);
  assert.match(refused.stderr, /gave up after 1s: every rules suite offset \(300\) is leased or its ports are in use/);
  const waiter = h.run("c", ["--port-offset", "300"]);
  await waiter.waitFor(/every offset \(300\) is leased or in use; waited/);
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
