// The functions emulator suites (functions/test/*.integration.test.js, scripts/verify/run-functions-emulator-suite.sh) hold
// the server lifecycle cases (Q-07 restore, the F17 pins, Guide upgrade, anchors). Until this test the full merge gate
// and the release receipts ran only the unit tests (cd functions && npm test): a full gate log on 110d60c7 has no line
// from dmv2-emulator.integration.test.js. Every path that runs the Functions unit tests must run the emulator suites too,
// on a port offset no other emulator set in the same gate or on the same Mac uses.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawn, spawnSync } = require("node:child_process");
const { EventEmitter } = require("node:events");
const { GATES } = require("./diff-risk");

const REPO = path.resolve(__dirname, "../..");
const read = (file) => fs.readFileSync(path.join(REPO, file), "utf8");
const SUITE = "scripts/verify/run-functions-emulator-suite.sh";
const STEP = new RegExp("^" + SUITE.replace(/[.]/g, "\\.") + " --port-offset (\\d+)$");

// The ports the suite opens at offset 0: firebase.rules-test.json plus the defaults the suite script fills in.
function suitePorts(offset) {
  const config = JSON.parse(read("firebase.rules-test.json"));
  const filled = read(SUITE).match(/Object\.entries\((\{ hub: \d+[^}]*\})\)/);
  assert.ok(filled, SUITE + " no longer fills in hub, logging, eventarc and tasks the way this test reads them");
  const defaults = Function("return " + filled[1])();
  const ports = { ...defaults };
  for (const [name, value] of Object.entries(config.emulators)) if (typeof value?.port === "number") ports[name] = value.port;
  return Object.values(ports).map((port) => port + offset);
}

// Each emulator set that can run beside the gate's suite: the build-slot offsets local-build leases, the default suite,
// and the fixed offsets of the rules and lifecycle suites (their OFFSET= default). Those two open only hub and logging of
// the emulators this suite fills in; counting eventarc and tasks for them too only makes the check stricter.
function takenPorts() {
  const table = spawnSync("bash", ["-c", 'source scripts/dev/emulator-ports.sh; echo "${EMU_PORT_BASES[*]}"; echo "${EMU_DEFAULT_PORTS[*]} ${EMU_BAD_PORTS[*]}"; echo "$EMU_OFFSET_MIN $EMU_OFFSET_MAX $EMU_OFFSET_STEP"'], { cwd: REPO, encoding: "utf8" });
  assert.equal(table.status, 0, table.stderr);
  const [bases, fixed, range] = table.stdout.trim().split("\n").map((line) => line.split(" ").map(Number));
  const taken = new Map(fixed.map((port) => [port, "a Firebase default or a port Node fetch refuses"]));
  for (let offset = range[0]; offset <= range[1]; offset += range[2]) {
    for (const base of bases) taken.set(base + offset, "build-slot offset " + offset);
  }
  for (const script of ["scripts/verify/run-rules-suite.sh", "scripts/verify/run-lifecycle-equivalence.sh"]) {
    const offset = Number(read(script).match(/^OFFSET=(\d+)$/m)[1]);
    for (const port of suitePorts(offset)) taken.set(port, script + " at offset " + offset);
  }
  for (const port of suitePorts(0)) taken.set(port, "the default-offset suite");
  return taken;
}

function gateOffset(steps) {
  const matches = steps.map((step) => step.match(STEP)).filter(Boolean);
  assert.equal(matches.length, 1, "expected one step '" + SUITE + " --port-offset N' in: " + steps.join("; "));
  return Number(matches[0][1]);
}

test("the full merge gate runs the functions emulator suites", () => {
  gateOffset(GATES.full);
});

test("the gate's emulator suite offset collides with no other emulator set", () => {
  const taken = takenPorts();
  const offset = gateOffset(GATES.full);
  const clashes = suitePorts(offset).filter((port) => taken.has(port)).map((port) => port + " (" + taken.get(port) + ")");
  assert.deepEqual(clashes, [], "offset " + offset + " reuses ports");
});

test("no lower tier covers functions/**, so only the full gate carries the suite", () => {
  const { judge, SHORT_ROWS } = require("./risk-tier");
  assert.equal(judge([{ path: "functions/src/restore.js", status: "M", oldMode: "100644", newMode: "100644" }]).gate, "full");
  assert.ok(!GATES.design.some((step) => step.includes(SUITE)), "design");
  for (const [kind, rows] of Object.entries(SHORT_ROWS)) assert.ok(!rows.some((row) => row.cmd.includes(SUITE)), kind);
});

test("the release receipts run the emulator suites with the gate's offset after local-build", () => {
  const line = read("scripts/release/release-verify.sh").split("\n").find((l) => l.startsWith("run_gate local_build "));
  assert.ok(line, "release-verify.sh has no local_build gate");
  const command = line.match(/-c '([^']*)'/)[1].split(" && ");
  assert.equal(command[0], "./scripts/local-build.sh --gate");
  assert.equal(gateOffset(command.slice(1)), gateOffset(GATES.full));
});

// The suite's ports are fixed per offset, so two runs at one offset on one Mac (two lanes' gates, or a gate and
// release-verify) must take turns. These cases run the gate's own step with a fake firebase that holds the "ports"
// until the test releases it.
// firebase: "node" plays firebase-tools as it is: a node CLI that starts its emulator detached. The fake lsof reports
// a port as listening while the pid in listen-<port> lives.
function leaseHarness({ firebase = "bash" } = {}) {
  const root = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "emulator-lease-test-"));
  const bin = path.join(root, "bin");
  fs.mkdirSync(bin);
  const log = path.join(root, "firebase.log");
  const nodeFirebase = [
    "#!/usr/bin/env node",
    'const fs = require("node:fs");',
    'const path = require("node:path");',
    'const { spawn } = require("node:child_process");',
    "const { LEASE_TEST_ROOT: root, LEASE_TEST_LOG: log, RUN_TAG: tag } = process.env;",
    'const config = JSON.parse(fs.readFileSync(process.argv[process.argv.indexOf("--config") + 1], "utf8"));',
    "const idle = 'const fs = require(\"fs\"); setInterval(() => { if (!fs.existsSync(process.argv[1])) process.exit(0); }, 1000);';",
    'const emulator = spawn(process.execPath, ["-e", idle, root], { detached: true, stdio: "ignore" });',
    "emulator.unref();",
    'fs.appendFileSync(path.join(root, "emulators"), emulator.pid + "\\n");',
    'fs.writeFileSync(path.join(root, "listen-" + config.emulators.firestore.port), String(emulator.pid));',
    'fs.appendFileSync(log, "start " + tag + "\\n");',
    'process.stderr.write("fake firebase started " + tag + "\\n");',
    "setInterval(() => {",
    '  if (!fs.existsSync(path.join(root, "release-" + tag))) return;',
    '  fs.appendFileSync(log, "end " + tag + "\\n");',
    "  emulator.kill(\"SIGKILL\");",
    "  process.exit(0);",
    "}, 100);",
  ];
  fs.writeFileSync(path.join(bin, "firebase"), (firebase === "node" ? nodeFirebase : [
    "#!/bin/bash",
    'echo "start $RUN_TAG" >> "$LEASE_TEST_LOG"',
    'echo "fake firebase started $RUN_TAG" >&2',
    'while [ ! -e "$LEASE_TEST_ROOT/release-$RUN_TAG" ]; do sleep 0.1; done',
    'echo "end $RUN_TAG" >> "$LEASE_TEST_LOG"',
  ]).join("\n") + "\n", { mode: 0o755 });
  // The rules suite passes over an offset whose ports are listening; a real suite on this Mac must not steer these cases.
  fs.writeFileSync(path.join(bin, "lsof"), [
    "#!/bin/bash",
    'for arg in "$@"; do case "$arg" in -tiTCP:*) port="${arg#-tiTCP:}" ;; esac; done',
    'pid="$(cat "$LEASE_TEST_ROOT/listen-$port" 2>/dev/null)" && kill -0 "$pid" 2>/dev/null || exit 1',
    'echo "$pid"',
  ].join("\n") + "\n", { mode: 0o755 });
  const listener = () => {
    const name = fs.readdirSync(root).find((file) => file.startsWith("listen-"));
    return name && { port: Number(name.slice("listen-".length)), pid: Number(fs.readFileSync(path.join(root, name), "utf8")) };
  };
  const events = () => (fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n").filter(Boolean) : []);
  const step = GATES.full.find((s) => STEP.test(s));
  const groups = [];
  const changes = new EventEmitter();
  function run(tag, env = {}, command = step) {
    const child = spawn("bash", ["-c", command], {
      cwd: REPO,
      detached: true,
      env: sealedEnv({
        PATH: bin + ":" + process.env.PATH,
        RUN_TAG: tag,
        LEASE_TEST_LOG: log,
        LEASE_TEST_ROOT: root,
        PARENTODO_EMULATOR_LEASE_DIR: root,
        PARENTODO_EMULATOR_LEASE_POLL_SECONDS: "1",
        ...env,
      }),
    });
    groups.push(child.pid);
    let stderr = "";
    let closed = false;
    child.stderr.on("data", (chunk) => {
      stderr += chunk;
      changes.emit("change");
    });
    child.on("close", () => {
      closed = true;
      changes.emit("change");
    });
    child.stdout.resume();
    const done = new Promise((resolve) => child.on("close", (code, signal) => resolve({ code, signal, stderr })));
    const exited = new Promise((resolve) => child.on("exit", resolve));
    return { child, done, exited, closed: () => closed, stderr: () => stderr, release: () => fs.writeFileSync(path.join(root, "release-" + tag), "") };
  }
  async function within(promise, what) {
    let timer;
    const late = new Promise((_, reject) => (timer = setTimeout(() => reject(new Error("timed out waiting for " + what + "; firebase log: " + events().join(", "))), 600000)));
    try {
      return await Promise.race([promise, late]);
    } finally {
      clearTimeout(timer);
    }
  }
  function until(predicate, what) {
    let check;
    const met = new Promise((resolve) => {
      check = () => predicate() && resolve();
      changes.on("change", check);
      check();
    });
    return within(met, what).finally(() => changes.off("change", check));
  }
  // A SIGKILLed suite never runs its trap, so its offset config stays in the repo root.
  function cleanup() {
    const emulators = path.join(root, "emulators");
    for (const pid of fs.existsSync(emulators) ? fs.readFileSync(emulators, "utf8").split("\n").filter(Boolean) : []) {
      try {
        process.kill(Number(pid), "SIGKILL");
      } catch {}
    }
    for (const pid of groups) {
      try {
        process.kill(-pid, "SIGKILL");
      } catch {}
      fs.rmSync(path.join(REPO, ".firebase-emulators.functions-suite." + pid + ".json"), { force: true });
    }
    fs.rmSync(root, { recursive: true, force: true });
  }
  return { run, events, until, within, cleanup, listener };
}

test("two gate runs at the same offset take turns on the emulator ports", async () => {
  const h = leaseHarness();
  try {
    const runs = { a: h.run("a"), b: h.run("b") };
    await h.until(() => h.events().length >= 1, "the first run to start firebase");
    const first = h.events()[0].split(" ")[1];
    const second = first === "a" ? "b" : "a";
    await h.until(() => /waiting for the emulator lease/.test(runs[second].stderr()), "the second run to wait for the lease");
    assert.deepEqual(h.events(), ["start " + first], "the second run started firebase while the first held the ports");
    runs[first].release();
    await h.until(() => h.events().includes("start " + second), "the second run after the first released");
    runs[second].release();
    const results = await h.within(Promise.all([runs.a.done, runs.b.done]), "both runs to finish");
    for (const result of results) assert.equal(result.code, 0, result.stderr);
    assert.deepEqual(h.events(), ["start " + first, "end " + first, "start " + second, "end " + second]);
    assert.match(results[second === "a" ? 0 : 1].stderr, /waiting for the emulator lease .*parentodo-emu-offset-450\.lock, held by pid \d+/);
  } finally {
    h.cleanup();
  }
});

test("a run that cannot get the lease in time fails with a message and never starts firebase", async () => {
  const h = leaseHarness();
  try {
    const holder = h.run("holder");
    await h.until(() => h.events().includes("start holder"), "the holder to start firebase");
    const late = await h.within(h.run("late", { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "2" }).done, "the late run to give up");
    assert.equal(late.code, 2, late.stderr);
    assert.match(late.stderr, /gave up after 2s waiting for the emulator lease .*port offset 450 \(pid \d+ \(functions emulator suite/);
    assert.ok(!h.events().includes("start late"));
    holder.release();
    assert.equal((await h.within(holder.done, "the holder to finish")).code, 0);
  } finally {
    h.cleanup();
  }
});

test("a killed run keeps the lease while its emulators live and frees it when they die", async () => {
  const h = leaseHarness();
  try {
    const killed = h.run("killed");
    await h.until(() => h.events().includes("start killed"), "the run to start firebase");
    killed.child.kill("SIGKILL");
    await h.within(killed.exited, "the killed run to exit");
    const blocked = h.run("blocked", { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "18000" });
    const reported = /held by pid \d+ \(functions emulator suite, [^)]*\), which has exited; emulators it started still hold the lease/;
    await h.until(() => reported.test(blocked.stderr()) || blocked.closed(), "the blocked run to report who holds the lease");
    assert.match(blocked.stderr(), reported);
    assert.ok(!h.events().includes("start blocked"), "a run started while the killed run's emulators still held the ports");
    process.kill(-blocked.child.pid, "SIGKILL");
    await h.within(blocked.exited, "the blocked run to exit");
    process.kill(-killed.child.pid, "SIGKILL");
    const next = h.run("next");
    await h.until(() => h.events().includes("start next"), "the next run after the killed run's emulators died");
    next.release();
    assert.equal((await h.within(next.done, "the next run to finish")).code, 0);
  } finally {
    h.cleanup();
  }
});

test("a killed firebase CLI whose detached emulator still listens keeps the next run out", async () => {
  const h = leaseHarness({ firebase: "node" });
  try {
    const killed = h.run("killed");
    await h.until(() => (h.events().includes("start killed") && h.listener()) || killed.closed(), "the killed run's firebase to start its emulator");
    const listener = h.listener();
    assert.ok(listener, "the killed run ended before its firebase started an emulator: " + killed.stderr());
    const { port, pid } = listener;
    process.kill(-killed.child.pid, "SIGKILL");
    await h.within(killed.exited, "the killed run to exit");
    const blocked = h.run("blocked", { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "2" });
    await h.until(() => h.events().includes("start blocked") || blocked.closed(), "the blocked run to start firebase or give up");
    assert.ok(!h.events().includes("start blocked"), "a run started firebase while the killed run's emulator (pid " + pid + ") still listened on port " + port);
    const result = await h.within(blocked.done, "the blocked run to give up");
    assert.equal(result.code, 2, result.stderr);
    assert.match(result.stderr, new RegExp("gave up after 2s waiting for the emulator lease .*port " + port + " \\(pid " + pid));
    process.kill(pid, "SIGKILL");
    const next = h.run("next");
    await h.until(() => h.events().includes("start next"), "the next run once the orphaned emulator exited");
    next.release();
    assert.equal((await h.within(next.done, "the next run to finish")).code, 0);
  } finally {
    h.cleanup();
  }
});

test("the rules suite takes the same lease on its fixed offset, which two build slots can run at once", async () => {
  const h = leaseHarness();
  try {
    const rules = "scripts/verify/run-rules-suite.sh";
    const holder = h.run("holder", {}, rules);
    await h.until(() => h.events().includes("start holder"), "the holder to start firebase");
    // A run without --port-offset would take the next free rules offset; --port-offset 300 waits for the holder's lease.
    const late = await h.within(h.run("late", { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "2" }, rules + " --port-offset 300").done, "the late run to give up");
    assert.equal(late.code, 2, late.stderr);
    assert.match(late.stderr, /\[firestore rules suite\] gave up after 2s waiting for the emulator lease .*parentodo-emu-offset-300\.lock/);
    assert.ok(!h.events().includes("start late"));
    holder.release();
    assert.equal((await h.within(holder.done, "the holder to finish")).code, 0);
  } finally {
    h.cleanup();
  }
});
