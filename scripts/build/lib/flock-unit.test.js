const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { once } = require("node:events");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { firstText } = require("./test-wait");

const LIB = path.join(__dirname, "flock-unit.sh");

// A lock file of this test's own: the real one is held for the whole of a merge gate, which also runs this file.
function ownLock(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "flock-unit-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const lock = path.join(dir, "dev-build.lock");
  return { dir, lock, env: { ...process.env, PARENTODO_DEV_LOCK_PATH: lock, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" } };
}
const sh = (env, script, ...args) => spawnSync("bash", ["-c", '. "$0"; ' + script, LIB, ...args], { env, encoding: "utf8" });
// A process that takes the lock, prints "held" and keeps it until its stdin ends or it is killed.
async function holder(t, env, kind, label, cwd) {
  const child = spawn("bash", ["-c", '. "$0"; lock_take "$1" "$2" && echo held && read -r _', LIB, kind, label], { env, cwd, stdio: ["pipe", "pipe", "inherit"] });
  t.after(() => child.kill("SIGKILL"));
  assert.equal(await firstText(child, child.stdout), "held\n");
  const gone = once(child, "exit");
  return { pid: child.pid, release: () => { child.stdin.end(); return gone; }, kill: () => { child.kill("SIGKILL"); return gone; } };
}

test("lock_holder prints pid, kind, label, cwd and start time while the lock is held, and nothing once the holder is gone", async (t) => {
  const { dir, lock, env } = ownLock(t);
  assert.equal(sh(env, "lock_holder").status, 1, "a lock nobody ever took reads as held");
  const gate = await holder(t, env, "gate", "run-merge-gate.sh --base dev/build", dir);
  const held = sh(env, "lock_holder");
  assert.equal(held.status, 0, held.stderr);
  const record = /^pid=(\d+)\nkind=gate\nlabel=run-merge-gate\.sh --base dev\/build\ncwd=(.*)\nsince=(\d+)\n$/.exec(held.stdout);
  assert.ok(record, held.stdout);
  assert.deepEqual([record[1], record[2]], [String(gate.pid), dir]);
  assert.ok(Math.abs(Date.now() / 1000 - Number(record[3])) < 3600, "since is the second the taker got the lock: " + held.stdout);
  await gate.release();
  const free = sh(env, "lock_holder");
  assert.equal(free.status, 1, free.stdout + free.stderr);
  assert.equal(free.stdout, "");
  assert.match(fs.readFileSync(lock, "utf8"), /^kind=gate$/m, "the record outlives its holder, so only the flock says who holds the lock");
});

test("SIGKILL of the holder frees the lock", async (t) => {
  const { dir, env } = ownLock(t);
  const gate = await holder(t, env, "gate", "a gate", dir);
  assert.equal(sh(env, "lock_take push again").status, 2);
  await gate.kill();
  const next = sh(env, "lock_take push again && lock_holder");
  assert.equal(next.status, 0, next.stderr);
  assert.match(next.stdout, /^kind=push$/m);
});

test("a second taker waits, names the holder, and takes the lock when the holder lets go", async (t) => {
  const { dir, env } = ownLock(t);
  const gate = await holder(t, env, "gate", "the first gate", dir);
  const waiter = spawn("bash", ["-c", '. "$0"; lock_take push "git push origin lane" && lock_holder', LIB],
    { env: { ...env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "18000", PARENTODO_DEV_LOCK_POLL_SECONDS: "1" }, stdio: ["ignore", "pipe", "pipe"] });
  t.after(() => waiter.kill("SIGKILL"));
  const said = await firstText(waiter, waiter.stderr);
  assert.match(said, new RegExp("^dev-build-lock: 'git push origin lane' waits for " + env.PARENTODO_DEV_LOCK_PATH + ", held by pid " + gate.pid + " \\(kind gate, label the first gate, cwd " + dir + "\\); waited \\d+s of 18000s\n"));
  await gate.release();
  assert.match(await firstText(waiter, waiter.stdout), /^kind=push$/m);
});

test("a taker whose wait runs out returns 2 and names the holder", async (t) => {
  const { dir, env } = ownLock(t);
  const gate = await holder(t, env, "gate", "a gate", dir);
  const r = sh(env, "lock_take push late");
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, new RegExp("dev-build-lock: 'late' gave up after 0s: .* still held by pid " + gate.pid + " \\(kind gate, label a gate, cwd "));
  assert.equal(sh(env, "lock_holder").stdout.split("\n")[0], "pid=" + gate.pid, "a taker that gave up wrote the record");
});

// Pre-review attack B3. The waiter opened the file before it was removed. It then got a flock on a file no path names
// and wrote its record into a new file that nobody held, so the next taker took the lock beside it.
test("a taker that waited while the lock file was removed holds the file the path names when it gets the lock", async (t) => {
  const { dir, lock, env } = ownLock(t);
  const first = await holder(t, env, "gate", "the first gate", dir);
  const waiter = spawn("bash", ["-c", '. "$0"; lock_take push "a waiting push" && echo held && read -r _', LIB],
    { env: { ...env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "18000", PARENTODO_DEV_LOCK_POLL_SECONDS: "1" }, stdio: ["pipe", "pipe", "pipe"] });
  t.after(() => waiter.kill("SIGKILL"));
  assert.match(await firstText(waiter, waiter.stderr), /^dev-build-lock: 'a waiting push' waits for /);
  fs.unlinkSync(lock);
  await first.release();
  assert.equal(await firstText(waiter, waiter.stdout), "held\n");
  const held = sh(env, "lock_holder");
  assert.equal(held.status, 0, "the lock file is free while the waiter believes it holds the lock");
  assert.equal(held.stdout.split("\n")[0], "pid=" + waiter.pid);
  assert.equal(sh(env, "lock_take push late").status, 2, "a second taker got the lock beside the waiter");
});

// The order is the one the arena judge measured (V2, V3): a fresh open must fail to take the lock first, then the
// inherited fd must take it, and that fd must be the lock file.
test("lock_mine is true only in a process that inherited the held lock", async (t) => {
  const { dir, lock, env } = ownLock(t);
  const openOnly = 'exec 195>>"$PARENTODO_DEV_LOCK_PATH"; lock_mine';
  assert.equal(sh(env, "lock_mine").status, 1, "no fd 195 at all");
  assert.equal(sh(env, openOnly).status, 1, "fd 195 is open on the lock file, but nobody holds the lock");
  assert.equal(sh(env, openOnly + '; lock_holder').status, 1, "lock_mine took the lock while it answered no");
  assert.equal(sh(env, "lock_take gate x && lock_mine").status, 0, "the taker itself");
  assert.equal(sh(env, 'lock_take gate x && bash -c \'. "$1"; lock_mine\' _ "$0"').status, 0, "a child of the taker");
  assert.equal(sh(env, "lock_take gate x && lock_drop; lock_mine").status, 1, "after lock_drop");
  const other = await holder(t, env, "gate", "another process", dir);
  assert.equal(sh(env, openOnly).status, 1, "fd 195 is open on the lock file, and another process holds the lock");
  await other.release();
  // The same-inode rule: this shell holds a lock on another file, and somebody else holds the real one.
  const elsewhere = path.join(dir, "elsewhere.lock");
  const real = await holder(t, { ...env, PARENTODO_DEV_LOCK_PATH: elsewhere }, "gate", "real", dir);
  assert.equal(sh(env, 'lock_take gate x && PARENTODO_DEV_LOCK_PATH="$1" lock_mine', elsewhere).status, 1, "fd 195 holds a lock on a file that is not the lock file");
  await real.release();
  assert.ok(fs.existsSync(lock));
});

// Pre-review attack r8, R8-B2: the record has one field a line, so text after a line break in a field read as a field
// of its own: lead= made a push the lead's, kind=gate made a push a gate.
test("lock_take refuses a kind, a label or a folder that holds a line break, and takes no lock", (t) => {
  const { dir, lock, env } = ownLock(t);
  const folder = path.join(dir, "w\nlead=0123");
  fs.mkdirSync(folder);
  const rows = {
    "a label with a lead= line": [dir, 'lock_take push "$1"', "git push\nlead=0123"],
    "a label with a kind= line": [dir, 'lock_take push "$1"', "git push\nkind=gate"],
    "a kind with a second line": [dir, 'lock_take "$1" x', "push\nkind=gate"],
    "a folder with a lead= line": [folder, "lock_take push x"],
  };
  for (const [how, [cwd, script, ...args]] of Object.entries(rows)) {
    const r = spawnSync("bash", ["-c", '. "$0"; ' + script + " && lock_holder", LIB, ...args], { env, cwd, encoding: "utf8" });
    assert.equal(r.status, 2, how + ": " + r.stdout + r.stderr);
    assert.match(r.stderr, /^dev-build-lock: the kind, the label or the folder of this taker holds a line break, and the holder record has one field a line, so what follows the break would read as a field of its own \(lead=, kind=\)\. Fix: run it from a folder and with arguments that hold no line break\.\n$/, how);
    assert.equal(fs.existsSync(lock), false, how + ": the refused taker wrote a record");
  }
  assert.equal(sh(env, "lock_take push x && lock_holder").status, 0, "control: a taker without a line break");
});

// The premise study: PARENTODO_DEV_LOCK_PATH used to replace the lock of this Mac in every question, so whoever set it
// (node -e, bash -k) asked a lock that nobody holds. It names the lock a test takes, and adds that lock to a question.
test("lock_checked names the lock of this Mac always, and PARENTODO_DEV_LOCK_PATH only adds a lock", (t) => {
  const { lock, env } = ownLock(t);
  const thisMac = "/tmp/parentodo-dev-build.lock";
  const none = { ...env };
  delete none.PARENTODO_DEV_LOCK_PATH;
  assert.equal(sh(none, "lock_checked").stdout, thisMac + "\n");
  assert.equal(sh(env, "lock_checked").stdout, thisMac + "\n" + lock + "\n");
  assert.equal(sh({ ...env, PARENTODO_DEV_LOCK_PATH: thisMac }, "lock_checked").stdout, thisMac + "\n");
  assert.equal(sh(env, "lock_path").stdout, lock + "\n", "a taker under a lock path of its own takes that lock, never the lock of this Mac");
});
