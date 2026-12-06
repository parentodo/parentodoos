// functions-deps.sh: the install lock that 50-functions-tests.sh takes before it installs the functions dependencies.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawn, spawnSync } = require("node:child_process");
const { sealedEnv } = require("./test-env");

// Each waiter takes the turn, marks itself inside for 0.2 s, records how many were inside, and ends the turn.
const WAITER = [
  'source "$LIB"',
  'functions_install_turn "$LOCK" || exit',
  'mkdir "$INSIDE/$$"; ls "$INSIDE" | wc -l | tr -d " " >> "$COUNTS"; sleep 0.2; rmdir "$INSIDE/$$"',
  'functions_install_turn_end "$LOCK"',
].join("\n");

function sandbox(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "functions-deps-lock-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const lib = path.join(root, "lib");
  fs.mkdirSync(lib);
  for (const f of ["functions-deps.sh", "proc-start.sh"]) fs.copyFileSync(path.join(__dirname, f), path.join(lib, f));
  const cache = path.join(root, "cache");
  fs.mkdirSync(cache);
  return { root, lib: path.join(lib, "functions-deps.sh"), lock: path.join(cache, "key.lock"), inside: path.join(root, "inside"), counts: path.join(root, "counts") };
}

// onStderr: called with each chunk a waiter prints, so a test can act on what it says.
function waiters(box, count, signal, extra = {}, onStderr = () => {}) {
  fs.rmSync(box.inside, { recursive: true, force: true });
  fs.mkdirSync(box.inside);
  fs.writeFileSync(box.counts, "");
  const env = sealedEnv({ PATH: process.env.PATH, LIB: box.lib, LOCK: box.lock, INSIDE: box.inside, COUNTS: box.counts, ...extra });
  return Promise.all(Array.from({ length: count }, () => new Promise((resolve) => {
    const child = spawn("bash", ["-c", WAITER], { env, signal, stdio: ["ignore", "ignore", "pipe"] });
    let stderr = "";
    child.stderr.on("data", (chunk) => { stderr += chunk; onStderr(String(chunk)); });
    child.on("error", () => {});
    child.on("close", (code) => resolve({ code, stderr }));
  })));
}

function deadLock(lock, owner) {
  fs.mkdirSync(lock);
  fs.writeFileSync(path.join(lock, "owner"), owner + "\n");
}

function assertOneAtATime(box, runs, label) {
  for (const r of runs) assert.equal(r.code, 0, `${label}: ${r.stderr}`);
  const counts = fs.readFileSync(box.counts, "utf8").trim().split("\n").map(Number);
  assert.equal(counts.length, runs.length, `${label}: not every waiter got the turn`);
  assert.equal(Math.max(...counts), 1, `${label}: two waiters held the turn at once`);
  assert.deepEqual(fs.readdirSync(path.dirname(box.lock)), [], `${label}: a lock, reap or grave entry was left behind`);
}

const deadPid = () => spawnSync("true").pid;
const EPOCH = "Thu Jan  1 00:00:00 1970";

// A holder killed with SIGKILL leaves its lock. The 95c8d351 takeover renamed whatever lock it found and moved a live
// one back with mv -n, which macOS lets overwrite a dangling symlink: 3 of 40 loops had 2 holders (review of 95c8d351).
// By chance, so 40 loops; the 2 gate tests below force the races every run.
test("6 waiters on a dead holder's lock take the turn one at a time, 40 times over", { timeout: 1800000 }, async (t) => {
  const box = sandbox(t);
  for (let loop = 0; loop < 40; loop += 1) {
    deadLock(box.lock, `${deadPid()} ${EPOCH}`);
    assertOneAtATime(box, await waiters(box, 6, t.signal), `loop ${loop}`);
  }
});

// FUNCTIONS_LOCK_TEST_GATE: a waiter that has read a dead owner waits at the gate (see functions-deps.sh).
async function untilFiles(dir, prefix, count) {
  while (fs.readdirSync(dir).filter((f) => f.startsWith(prefix)).length < count) await new Promise((r) => setTimeout(r, 50));
}

// All 6 waiters read the same dead owner, then go on together: they race for one dead lock in every loop.
test("waiters forced to race for one dead lock still take the turn one at a time", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  for (let loop = 0; loop < 5; loop += 1) {
    const gate = path.join(box.root, `gate${loop}`);
    fs.writeFileSync(gate, "");
    deadLock(box.lock, `${deadPid()} ${EPOCH}`);
    const run = waiters(box, 6, t.signal, { FUNCTIONS_LOCK_TEST_GATE: gate, FUNCTIONS_LOCK_TEST_GATE_SECONDS: "600" });
    await untilFiles(box.root, `gate${loop}.at.`, 6);
    fs.rmSync(gate);
    assertOneAtATime(box, await run, `loop ${loop}`);
  }
});

// The r1 bug in any lock form: a waiter that read a dead owner, and went on only after another waiter had taken the dead
// lock over and taken a new one, must not rename that new, live lock away. Waiter A stops at the gate; B takes over and
// holds the turn; then A goes on. A takeover with no reap guard or owner recheck lets A in beside B, every run.
test("a waiter that read a dead owner does not take over the live lock made after it", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  const gate = path.join(box.root, "gate");
  const release = path.join(box.root, "release");
  const held = path.join(box.root, "held");
  fs.writeFileSync(gate, "");
  fs.writeFileSync(release, "");
  deadLock(box.lock, `${deadPid()} ${EPOCH}`);
  const free = () => fs.rmSync(release, { force: true });
  // A ends its wait (prints "waiting for") or enters; either way B may then let go.
  const a = waiters(box, 1, t.signal, { FUNCTIONS_LOCK_TEST_GATE: gate, FUNCTIONS_LOCK_TEST_GATE_SECONDS: "600" }, (text) => { if (text.includes("FUNCTIONS: waiting for")) free(); });
  await untilFiles(box.root, "gate.at.", 1);
  const b = new Promise((resolve) => {
    const child = spawn("bash", ["-c", [
      'source "$LIB"', 'functions_install_turn "$LOCK" || exit',
      'mkdir "$INSIDE/b"; ls "$INSIDE" | wc -l | tr -d " " >> "$COUNTS"; : > "$HELD"',
      'while [ -e "$RELEASE" ]; do sleep 0.05; done', 'rmdir "$INSIDE/b"', 'functions_install_turn_end "$LOCK"'].join("\n")],
      { env: sealedEnv({ PATH: process.env.PATH, LIB: box.lib, LOCK: box.lock, INSIDE: box.inside, COUNTS: box.counts, RELEASE: release, HELD: held }), signal: t.signal, stdio: "ignore" });
    child.on("error", () => {});
    child.on("close", resolve);
  });
  while (!fs.existsSync(held)) await new Promise((r) => setTimeout(r, 50));
  fs.rmSync(gate);
  const [runA] = await a.finally(free);
  assert.equal(await b, 0, "the holder that took the dead lock over failed");
  assert.equal(runA.code, 0, runA.stderr);
  assert.deepEqual(fs.readFileSync(box.counts, "utf8").trim().split("\n").map(Number), [1, 1], "the paused waiter entered beside the holder that took the dead lock over");
  assert.deepEqual(fs.readdirSync(path.dirname(box.lock)), [], "a lock, reap or grave entry was left behind");
});

// The gate is read from the environment, so a shell that exported it reaches it in production too (review of 2ec65f77).
test("a test gate that nobody releases ends in a loud failure that names it, not a wait", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  const gate = path.join(box.root, "gate");
  fs.writeFileSync(gate, "");
  deadLock(box.lock, `${deadPid()} ${EPOCH}`);
  const [run] = await waiters(box, 1, t.signal, { FUNCTIONS_LOCK_TEST_GATE: gate, FUNCTIONS_LOCK_TEST_GATE_SECONDS: "1" });
  assert.equal(run.code, 1, run.stderr);
  assert.match(run.stderr, /FUNCTIONS: FUNCTIONS_LOCK_TEST_GATE=.*gate is set \(a test-only hook\): waiting up to 1 s/);
  assert.match(run.stderr, /FUNCTIONS: FUNCTIONS_LOCK_TEST_GATE=.*gate still exists after 1 s, and nothing released it\. Fix: unset FUNCTIONS_LOCK_TEST_GATE/);
  assert.equal(fs.readFileSync(box.counts, "utf8"), "", "the run took the turn");
});

// A limit test(1) cannot compare never tripped, and a huge one waited for decades; under run-checks.sh both were also
// silent (review of 855d8e27). Each is refused at once.
for (const seconds of ["abc", "1.5", "1e9", "99999999999999999999", "601", "1000000000"]) {
  test(`a test gate limit of ${seconds} seconds is refused at once with the fix, not waited on`, { timeout: 600000 }, async (t) => {
    const box = sandbox(t);
    const gate = path.join(box.root, "gate");
    fs.writeFileSync(gate, "");
    deadLock(box.lock, `${deadPid()} ${EPOCH}`);
    const [run] = await waiters(box, 1, t.signal, { FUNCTIONS_LOCK_TEST_GATE: gate, FUNCTIONS_LOCK_TEST_GATE_SECONDS: seconds });
    assert.equal(run.code, 1, run.stderr);
    assert.match(run.stderr, /FUNCTIONS: FUNCTIONS_LOCK_TEST_GATE_SECONDS='.*' is not a whole number of seconds from 0 to 600.*Fix: unset FUNCTIONS_LOCK_TEST_GATE and FUNCTIONS_LOCK_TEST_GATE_SECONDS/);
    assert.equal(fs.readFileSync(box.counts, "utf8"), "", "the run took the turn");
  });
}

// A run killed between its takeover rename and rm -rf leaves <lock>.grave.<pid>. A later run with that pid met a dead
// lock, the rename onto the full grave failed (ENOTEMPTY), and it retried with no sleep, forever (review of 1baa276d).
test("a grave left under this run's pid does not stop the takeover of a dead lock", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  deadLock(box.lock, `${deadPid()} ${EPOCH}`);
  fs.writeFileSync(box.counts, "");
  const env = sealedEnv({ PATH: process.env.PATH, LIB: box.lib, LOCK: box.lock, COUNTS: box.counts });
  const run = await new Promise((resolve) => {
    const child = spawn("bash", ["-c", 'mkdir -p "$LOCK.grave.$$/left"; source "$LIB"; functions_install_turn "$LOCK" || exit; echo 1 >> "$COUNTS"; functions_install_turn_end "$LOCK"'],
      { env, signal: t.signal, stdio: ["ignore", "ignore", "pipe"] });
    let stderr = "";
    child.stderr.on("data", (chunk) => { stderr += chunk; });
    child.on("error", () => {});
    child.on("close", (code) => resolve({ code, stderr }));
  });
  assert.equal(run.code, 0, run.stderr);
  assert.equal(fs.readFileSync(box.counts, "utf8").trim(), "1", "the run did not take the turn");
  assert.deepEqual(fs.readdirSync(path.dirname(box.lock)), [], "a lock, reap or grave entry was left behind");
});

// 50-functions-tests.sh sets its completion trap before it takes the turn. The turn replaced that trap with its own,
// so a set -u death after the install exited 0 and left the run's temp folder (#189).
test("taking the turn keeps the caller's EXIT trap", { timeout: 600000 }, (t) => {
  const box = sandbox(t);
  const run = spawnSync("bash", ["-c", 'source "$LIB"; trap "echo caller" EXIT; functions_install_turn "$LOCK" || exit; trap -p EXIT; functions_install_turn_end "$LOCK"'],
    { env: sealedEnv({ PATH: process.env.PATH, LIB: box.lib, LOCK: box.lock }), encoding: "utf8" });
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.stdout, "trap -- 'echo caller' EXIT\ncaller\n");
  assert.deepEqual(fs.readdirSync(path.dirname(box.lock)), [], "a lock, reap or grave entry was left behind");
});

// A lock whose pid a new process took looks alive to kill -0; its start time tells it apart.
test("a lock whose pid now names another process is taken over, not waited for", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  const other = spawn("sleep", ["600"], { stdio: "ignore" });
  t.after(() => other.kill("SIGKILL"));
  deadLock(box.lock, `${other.pid} ${EPOCH}`);
  assertOneAtATime(box, await waiters(box, 3, t.signal), "reused pid");
});

// 2e8c8d06 (train 2) writes the lock as a symlink to its pid. A dead one is taken over too.
test("a dead holder's lock in the old symlink form is taken over", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  fs.symlinkSync(String(deadPid()), box.lock);
  assertOneAtATime(box, await waiters(box, 3, t.signal), "symlink lock");
});

// The lane test's cleanup deleted the cache folder while a waiter waited, and the waiter spun for 3 h 20 min: with the
// lock's parent gone, every attempt and every owner read failed, and the retry had no sleep (pid 53683, 2026-11-26).
test("a waiter whose cache folder is deleted while it waits makes the folder again and takes the turn", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  const live = spawn("sleep", ["600"], { stdio: "ignore" });
  t.after(() => live.kill("SIGKILL"));
  const start = spawnSync("bash", ["-c", 'source "$1"; proc_start "$2"', "bash", path.join(path.dirname(box.lib), "proc-start.sh"), String(live.pid)], { encoding: "utf8" }).stdout.trim();
  deadLock(box.lock, `${live.pid} ${start}`);
  let waiting;
  const isWaiting = new Promise((resolve) => { waiting = resolve; });
  const run = waiters(box, 1, t.signal, {}, (text) => { if (text.includes("FUNCTIONS: waiting for")) waiting(); });
  await isWaiting;
  fs.rmSync(path.dirname(box.lock), { recursive: true, force: true });
  const runs = await run;
  assert.equal(runs[0].code, 0, runs[0].stderr);
  assert.equal(fs.readFileSync(box.counts, "utf8").trim(), "1", "the waiter did not take the turn");
  assert.deepEqual(fs.readdirSync(path.dirname(box.lock)), [], "a lock, reap or grave entry was left behind");
});

// With a cache folder this user cannot write to (a read-only or full volume fails the same way), the lock can never be
// made. 8beed3f8 retried that with no sleep and no message, forever (review of 8beed3f8, finding 1).
test("a cache folder the lock cannot be made in is an error with the fix, not a wait", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  const cache = path.dirname(box.lock);
  fs.chmodSync(cache, 0o555);
  const [run] = await waiters(box, 1, t.signal).finally(() => fs.chmodSync(cache, 0o755));
  assert.equal(run.code, 1, run.stderr);
  assert.match(run.stderr, /FUNCTIONS: cannot create .*key\.lock\.new\.\d+, so no install lock can be taken\. Fix: let this user write to /);
  assert.equal(fs.readFileSync(box.counts, "utf8"), "", "the waiter took the turn without a lock");
});

test("a live holder is waited for, and the waiter takes the turn when it ends", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  const holder = spawn("bash", ["-c", 'source "$LIB"; functions_install_turn "$LOCK"; : > "$HELD"; sleep 2; functions_install_turn_end "$LOCK"'],
    { env: sealedEnv({ PATH: process.env.PATH, LIB: box.lib, LOCK: box.lock, HELD: path.join(box.root, "held") }), stdio: "ignore" });
  t.after(() => holder.kill("SIGKILL"));
  while (!fs.existsSync(path.join(box.root, "held"))) await new Promise((r) => setTimeout(r, 50));
  const runs = await waiters(box, 1, t.signal);
  assert.match(runs[0].stderr, /FUNCTIONS: waiting for '\d+ .+', which holds .*key\.lock/);
  assertOneAtATime(box, runs, "live holder");
});
