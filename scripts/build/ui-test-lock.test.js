const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");
const test = require("node:test");

const LIB = path.join(__dirname, "lib", "ui-test-lock.sh");
const UDID = "AAAAAAAA-1111-2222-3333-444444444444";
const OTHER = "BBBBBBBB-1111-2222-3333-444444444444";

// Each fixture gets its own lock dir and machine config dir, never the real ~/.config/parentodo.
function lockEnv(root) {
  // A short default wait, so no lock test can queue for the production hour.
  const env = { ...process.env, TMPDIR: root, PARENTODO_CONFIG_DIR: path.join(root, "config"), PARENTODO_UI_TEST_WAIT_SECONDS: "10" };
  delete env.PARENTODO_UI_TEST_MAX_CONCURRENT;
  return env;
}

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ui-lock-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return {
    root,
    lock: path.join(root, `parentodo-ui-test-${UDID}`),
    run(script) {
      return spawnSync("bash", ["-c", `source '${LIB}'\n${script}`], {
        encoding: "utf8",
        timeout: 15000,
        env: lockEnv(root),
      });
    },
  };
}

function writeStaleLock(f) {
  const dead = spawnSync("true").pid;
  fs.mkdirSync(f.lock, { recursive: true });
  fs.writeFileSync(path.join(f.lock, "pid"), `${dead}\n`);
  fs.writeFileSync(path.join(f.lock, "start"), "Mon Jan  1 00:00:00 2001\n");
  return dead;
}

function holdLock(root, udid = UDID) {
  const fifo = path.join(root, `hold-${udid}.fifo`);
  execFileSync("mkfifo", [fifo]);
  const holder = spawn("bash", ["-c",
    `source '${LIB}'; ui_test_lock_acquire '${udid}' holder; echo READY; read -r _ < '${fifo}'; ui_test_lock_release '${udid}'`,
  ], { env: lockEnv(root), stdio: ["ignore", "pipe", "pipe"] });
  let stderr = "";
  holder.stderr.on("data", (chunk) => { stderr += chunk; });
  const ready = new Promise((resolve, reject) => {
    let stdout = "";
    holder.stdout.on("data", (chunk) => { stdout += chunk; if (stdout.includes("READY\n")) resolve(); });
    holder.on("exit", (code) => reject(new Error(`holder exited ${code} before READY: ${stderr}`)));
  });
  return { fifo, holder, ready };
}

test("acquire then release in the owning shell removes the fresh lock", (t) => {
  const f = fixture(t);
  const result = f.run(`ui_test_lock_acquire '${UDID}' owner && ui_test_lock_release '${UDID}' && [ ! -d '${f.lock}' ] && echo GONE`);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /GONE/);
});

test("release from another shell leaves the owner's lock in place", (t) => {
  const f = fixture(t);
  assert.equal(f.run(`ui_test_lock_acquire '${UDID}' owner && echo HELD`).status, 0);
  assert.ok(fs.existsSync(f.lock));

  const foreign = f.run(`ui_test_lock_release '${UDID}' && [ -d '${f.lock}' ] && echo STILL_HELD`);
  assert.equal(foreign.status, 0, foreign.stderr);
  assert.match(foreign.stdout, /STILL_HELD/);
});

test("a live foreign owner refuses a second acquire and releases on its own exit", async (t) => {
  const f = fixture(t);
  const holder = holdLock(f.root);
  t.after(() => holder.holder.kill("SIGKILL"));
  await holder.ready;

  const denied = f.run(`ui_test_lock_acquire '${UDID}' second`);
  assert.equal(denied.status, 2);
  assert.match(denied.stderr, /another UI run owns/);

  fs.writeFileSync(holder.fifo, "go\n");
  await once(holder.holder, "exit");
  assert.equal(fs.existsSync(f.lock), false);
});

test("an incomplete owner record is refused and left in place", (t) => {
  const f = fixture(t);
  fs.mkdirSync(f.lock, { recursive: true });
  fs.writeFileSync(path.join(f.lock, "pid"), "1\n");

  const result = f.run(`ui_test_lock_acquire '${UDID}' second`);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /incomplete owner record/);
  assert.ok(fs.existsSync(f.lock));
  assert.equal(fs.readFileSync(path.join(f.lock, "pid"), "utf8").trim(), "1");
});

test("a stale foreign record is refused and left in place", (t) => {
  const f = fixture(t);
  const dead = writeStaleLock(f);

  const result = f.run(`ui_test_lock_acquire '${UDID}' second`);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /another UI run owns/);
  assert.match(result.stderr, /remove .* manually/);
  assert.equal(fs.readFileSync(path.join(f.lock, "pid"), "utf8").trim(), String(dead));
  assert.equal(fs.readFileSync(path.join(f.lock, "start"), "utf8").trim(), "Mon Jan  1 00:00:00 2001");
});

test("a foreign live pid with a mismatched start is still refused", (t) => {
  const f = fixture(t);
  fs.mkdirSync(f.lock, { recursive: true });
  fs.writeFileSync(path.join(f.lock, "pid"), `${process.pid}\n`);
  fs.writeFileSync(path.join(f.lock, "start"), "Mon Jan  1 00:00:00 2001\n");

  const result = f.run(`ui_test_lock_acquire '${UDID}' second`);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /another UI run owns/);
  assert.equal(fs.readFileSync(path.join(f.lock, "pid"), "utf8").trim(), String(process.pid));
});

test("two callers facing a stale foreign record both refuse and leave it in place", async (t) => {
  const f = fixture(t);
  const dead = writeStaleLock(f);

  const callers = [0, 1].map(() => spawn("bash", ["-c",
    `source '${LIB}'; ui_test_lock_acquire '${UDID}' caller`,
  ], { env: lockEnv(f.root), stdio: ["ignore", "pipe", "pipe"] }));
  const exits = await Promise.all(callers.map((child) => once(child, "exit").then(([code]) => code)));

  assert.deepEqual(exits, [2, 2]);
  assert.equal(fs.readFileSync(path.join(f.lock, "pid"), "utf8").trim(), String(dead));
  assert.equal(fs.readFileSync(path.join(f.lock, "start"), "utf8").trim(), "Mon Jan  1 00:00:00 2001");
  assert.deepEqual(fs.readdirSync(f.root).filter((name) => name.includes(".reclaim.")), []);
});

test("every UI execution entry point sources and uses the shared lock", () => {
  const entries = [
    path.join(__dirname, "xcodebuild-test.sh"),
    path.join(__dirname, "lib", "test-passes.sh"),
    path.join(__dirname, "..", "..", ".agents", "skills", "verify-onboarding", "scripts", "verify-onboarding.sh"),
  ];
  for (const entry of entries) {
    const source = fs.readFileSync(entry, "utf8");
    assert.match(source, /ui-test-lock\.sh/, `${entry} does not source the shared lock`);
    assert.match(source, /ui_test_lock_acquire/, `${entry} does not acquire the shared lock`);
    assert.match(source, /ui_test_lock_release/, `${entry} does not release the shared lock`);
  }
});

// opti (4-core i7) failed every paired UI run on the suite's 3-10 s waits at load 50-80, so a machine
// runs one UI test at a time unless its config proves it can hold two.
function setMachineCap(f, value) {
  fs.mkdirSync(path.join(f.root, "config"), { recursive: true });
  fs.writeFileSync(path.join(f.root, "config", "ui-test-max-concurrent"), `${value}\n`);
}

test("by default a second UI run waits for the running one, then proceeds", async (t) => {
  const f = fixture(t);
  const holder = holdLock(f.root, OTHER);
  t.after(() => holder.holder.kill("SIGKILL"));
  await holder.ready;

  const waiter = spawn("bash", ["-c", `source '${LIB}'; ui_test_lock_acquire '${UDID}' second && echo HELD`], {
    env: { ...lockEnv(f.root), PARENTODO_UI_TEST_WAIT_POLL_SECONDS: "0.2" }, stdio: ["ignore", "pipe", "pipe"],
  });
  t.after(() => waiter.kill("SIGKILL"));
  let out = ""; let err = "";
  waiter.stdout.on("data", (c) => { out += c; });
  waiter.stderr.on("data", (c) => { err += c; });
  await new Promise((resolve) => setTimeout(resolve, 1000));
  assert.equal(out, "", "the second run started while the first still ran");
  assert.match(err, /waiting for a UI run slot/);

  fs.writeFileSync(holder.fifo, "go\n");
  const [code] = await once(waiter, "exit");
  assert.equal(code, 0, err);
  assert.match(out, /HELD/);
});

test("a waiting UI run gives up after its timeout with a clear message and no lock", async (t) => {
  const f = fixture(t);
  const holder = holdLock(f.root, OTHER);
  t.after(() => holder.holder.kill("SIGKILL"));
  await holder.ready;

  const result = spawnSync("bash", ["-c", `source '${LIB}'\nui_test_lock_acquire '${UDID}' second`], {
    encoding: "utf8", timeout: 15000,
    env: { ...lockEnv(f.root), PARENTODO_UI_TEST_WAIT_SECONDS: "1", PARENTODO_UI_TEST_WAIT_POLL_SECONDS: "0.2" },
  });
  assert.equal(result.status, 2);
  assert.match(result.stderr, /gave up after \d+s waiting for a UI run slot/);
  assert.match(result.stderr, /at most 1 \(ui-test-max-concurrent\)/);
  assert.equal(fs.existsSync(f.lock), false);
});

// Review L1: at cap 1, two runs that started together both refused. They must queue and both run, one at a time.
test("two UI runs that start together at cap 1 both run, never at the same time", async (t) => {
  const f = fixture(t);
  const trace = path.join(f.root, "trace");
  const runs = [UDID, OTHER].map((udid) => spawn("bash", ["-c",
    `source '${LIB}'; ui_test_lock_acquire '${udid}' run || exit $?; echo "IN ${udid}" >> '${trace}'; sleep 1; echo "OUT ${udid}" >> '${trace}'; ui_test_lock_release '${udid}'`,
  ], { env: { ...lockEnv(f.root), PARENTODO_UI_TEST_WAIT_POLL_SECONDS: "0.2" }, stdio: ["ignore", "ignore", "pipe"] }));
  t.after(() => runs.forEach((child) => child.kill("SIGKILL")));
  const codes = await Promise.all(runs.map((child) => once(child, "exit").then(([code]) => code)));
  assert.deepEqual(codes, [0, 0]);
  const lines = fs.readFileSync(trace, "utf8").trim().split("\n").map((line) => line.split(" ")[0]);
  assert.deepEqual(lines, ["IN", "OUT", "IN", "OUT"]);
});

test("a machine configured for two UI runs admits a second simulator", async (t) => {
  const f = fixture(t);
  setMachineCap(f, 2);
  const holder = holdLock(f.root, OTHER);
  t.after(() => holder.holder.kill("SIGKILL"));
  await holder.ready;

  const admitted = f.run(`ui_test_lock_acquire '${UDID}' second && echo HELD`);
  assert.equal(admitted.status, 0, admitted.stderr);
  assert.match(admitted.stdout, /HELD/);
});

test("the environment overrides the machine file for one run", async (t) => {
  const f = fixture(t);
  setMachineCap(f, 2);
  const holder = holdLock(f.root, OTHER);
  t.after(() => holder.holder.kill("SIGKILL"));
  await holder.ready;

  const denied = spawnSync("bash", ["-c", `source '${LIB}'\nui_test_lock_acquire '${UDID}' second`], {
    encoding: "utf8", timeout: 15000, env: { ...lockEnv(f.root), PARENTODO_UI_TEST_MAX_CONCURRENT: "1", PARENTODO_UI_TEST_WAIT_SECONDS: "0" },
  });
  assert.equal(denied.status, 2);
});

test("a dead UI run on another simulator does not count toward the cap", (t) => {
  const f = fixture(t);
  const other = path.join(f.root, `parentodo-ui-test-${OTHER}`);
  fs.mkdirSync(other, { recursive: true });
  fs.writeFileSync(path.join(other, "pid"), `${spawnSync("true").pid}\n`);
  fs.writeFileSync(path.join(other, "start"), "Mon Jan  1 00:00:00 2001\n");

  assert.equal(f.run(`ui_test_lock_acquire '${UDID}' second`).status, 0);
});

test("an unreadable cap refuses instead of guessing", (t) => {
  const f = fixture(t);
  setMachineCap(f, "two");
  const result = f.run(`ui_test_lock_acquire '${UDID}' second`);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /ui-test-max-concurrent/);
  assert.equal(fs.existsSync(f.lock), false);
});

// A suite run once spun forever here: a waiter outlived its test, the fixture root was removed, and the
// admission mutex could never be taken again. A queued run must always end at its wait timeout.
test("acquire gives up at its wait timeout when the admission mutex cannot be taken", (t) => {
  const f = fixture(t);
  const admit = path.join(f.root, "parentodo-ui-admit");
  fs.mkdirSync(admit);
  fs.writeFileSync(path.join(admit, "pid"), `${process.pid}\n`);
  const result = spawnSync("bash", ["-c", `source '${LIB}'\nui_test_lock_acquire '${UDID}' stuck`], {
    encoding: "utf8", timeout: 15000, env: { ...lockEnv(f.root), PARENTODO_UI_TEST_WAIT_SECONDS: "1" },
  });
  assert.equal(result.status, 2, `signal=${result.signal} ${result.stderr}`);
  assert.match(result.stderr, /gave up after \d+s waiting for the UI admission lock/);
  assert.equal(fs.existsSync(f.lock), false);
});

// An admitted UI run holds a ticket and later its device lock; together they are one run, not two.
test("a run holding a ticket and its device lock counts once against the cap", (t) => {
  const f = fixture(t);
  const holder = spawn("bash", ["-c", `source '${LIB}'; ui_run_enter holder && ui_test_lock_acquire '${OTHER}' holder && echo READY && sleep 30`], {
    env: { ...lockEnv(f.root), PARENTODO_UI_TEST_MAX_CONCURRENT: "2" }, stdio: ["ignore", "pipe", "pipe"],
  });
  t.after(() => holder.kill("SIGKILL"));
  return new Promise((resolve, reject) => {
    let out = ""; let err = "";
    holder.stderr.on("data", (c) => { err += c; });
    holder.on("exit", (code) => reject(new Error(`holder exited ${code}: ${err}`)));
    holder.stdout.on("data", (c) => {
      out += c;
      if (!out.includes("READY")) return;
      const second = spawnSync("bash", ["-c", `source '${LIB}'\nui_test_lock_acquire '${UDID}' second && echo HELD`], {
        encoding: "utf8", timeout: 15000, env: { ...lockEnv(f.root), PARENTODO_UI_TEST_MAX_CONCURRENT: "2", PARENTODO_UI_TEST_WAIT_SECONDS: "1" },
      });
      holder.removeAllListeners("exit");
      try { assert.equal(second.status, 0, second.stderr); assert.match(second.stdout, /HELD/); resolve(); } catch (e) { reject(e); }
    });
  });
});
