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
// 8 loops by chance here; the next test forces the same race in every loop.
test("6 waiters on a dead holder's lock take the turn one at a time, 8 times over", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  for (let loop = 0; loop < 8; loop += 1) {
    deadLock(box.lock, `${deadPid()} ${EPOCH}`);
    assertOneAtATime(box, await waiters(box, 6, t.signal), `loop ${loop}`);
  }
});

// FUNCTIONS_LOCK_TEST_PAUSE holds every waiter between reading the dead owner and the takeover, so all 6 race for the
// same dead lock in every loop: the interleaving that broke 95c8d351 happens each time instead of by chance.
test("waiters forced to race for one dead lock still take the turn one at a time", { timeout: 600000 }, async (t) => {
  const box = sandbox(t);
  for (let loop = 0; loop < 5; loop += 1) {
    deadLock(box.lock, `${deadPid()} ${EPOCH}`);
    assertOneAtATime(box, await waiters(box, 6, t.signal, { FUNCTIONS_LOCK_TEST_PAUSE: "0.3" }), `loop ${loop}`);
  }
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
