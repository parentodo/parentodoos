const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { runRows, gateCache, parsePlan } = require("./gate-runner");

for (const key of Object.keys(process.env)) if (key.startsWith("PARENTODO_GATE_")) delete process.env[key];

const tmp = (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "gate-runner-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const quiet = () => {
  const lines = [];
  return { say: (l) => lines.push(l), lines };
};
const alive = (pid) => {
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return e.code !== "ESRCH";
  }
};
const waitFor = (f) => "for i in $(seq 1 1200); do [ -f " + f + " ] && break; sleep 0.05; done; [ -f " + f + " ]";

function git(cwd, ...args) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(r.status, 0, "git " + args.join(" ") + "\n" + r.stderr);
  return r.stdout.trim();
}

// A repo with one commit, and xcodebuild/xcrun stubs whose output is the toolchain the cache key reads.
function repo(t) {
  const dir = tmp(t);
  const bin = path.join(dir, "bin");
  fs.mkdirSync(bin);
  for (const tool of ["xcodebuild", "xcrun"]) {
    fs.writeFileSync(path.join(bin, tool), "#!/bin/sh\ncat \"" + path.join(dir, tool + ".out") + "\"\n", { mode: 0o755 });
    fs.writeFileSync(path.join(dir, tool + ".out"), tool + " 1\n");
  }
  const work = path.join(dir, "repo");
  git(dir, "init", "-q", work);
  git(work, "config", "user.email", "t@example.com");
  git(work, "config", "user.name", "T");
  fs.writeFileSync(path.join(work, "a.txt"), "a\n");
  git(work, "add", ".");
  git(work, "commit", "-qm", "base");
  return { dir, work, env: sealedEnv({ PATH: bin + path.delimiter + process.env.PATH }) };
}

test("rows run at the same time: each row waits for a file the other writes", async (t) => {
  const dir = tmp(t);
  const rows = ["touch " + dir + "/a; " + waitFor(dir + "/b"), "touch " + dir + "/b; " + waitFor(dir + "/a")];
  const result = await runRows({ rows, cwd: dir, logDir: dir, ...quiet() });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"]);
});

// Node passes no inherited fd to a row, so a row never holds the gate's lock. A row that pushes (a fixture in a script
// test) must not read the gate's lock settings as its own either.
test("a row does not get the dev/build lock settings of the gate", async (t) => {
  const dir = tmp(t);
  process.env.PARENTODO_DEV_LOCK_PATH = path.join(dir, "gate.lock");
  process.env.PARENTODO_DEV_LOCK_WAIT_SECONDS = "600";
  t.after(() => { delete process.env.PARENTODO_DEV_LOCK_PATH; delete process.env.PARENTODO_DEV_LOCK_WAIT_SECONDS; });
  const result = await runRows({ rows: ['echo "path=${PARENTODO_DEV_LOCK_PATH:-none} wait=${PARENTODO_DEV_LOCK_WAIT_SECONDS:-none} home=${HOME:+set}"'], cwd: dir, logDir: dir, ...quiet() });
  assert.equal(result.ok, true);
  assert.equal(fs.readFileSync(result.rows[0].log, "utf8"), "path=none wait=none home=set\n");
});

test("a job limit of 1 runs one row at a time", async (t) => {
  const dir = tmp(t);
  const rows = [1, 2, 3].map((n) => "echo start >> " + dir + "/seq; sleep 0.2; echo end >> " + dir + "/seq");
  const result = await runRows({ rows, cwd: dir, logDir: dir, jobs: 1, ...quiet() });
  assert.equal(result.ok, true);
  assert.equal(fs.readFileSync(dir + "/seq", "utf8"), "start\nend\n".repeat(3));
});

// The script tests once had to wait for local-build: two runs at once shared local-build-emulator.test.js's fixed
// /tmp/parentodo-emulators-repo, which is per run since 55171c03. Waiting cost the gate 94 s.
test("the script-test row runs beside local-build", async (t) => {
  const dir = tmp(t);
  const waitShort = (f) => "for i in $(seq 1 400); do [ -f " + f + " ] && break; sleep 0.05; done; [ -f " + f + " ]";
  const rows = [
    ": node --test 'scripts/**/*.test.js'; touch " + dir + "/a; " + waitShort(dir + "/b"),
    "true ~/.local/bin/buildslot scripts/local-build.sh --phase rules,functions,unit,integration,app; touch " + dir + "/b; " + waitShort(dir + "/a"),
  ];
  const out = quiet();
  const result = await runRows({ rows, cwd: dir, logDir: dir, ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"], out.lines.join("\n"));
});

test("the first failing row stops the others, kills their process groups, and starts no queued row", async (t) => {
  const dir = tmp(t);
  const rows = [
    "sleep 300 & echo $! > " + dir + "/term.pid; wait",
    "trap '' TERM; sleep 300 & echo $! > " + dir + "/stubborn.pid; wait",
    waitFor(dir + "/term.pid") + " && " + waitFor(dir + "/stubborn.pid") + " && echo broken && exit 3",
    "touch " + dir + "/queued-ran",
  ];
  const out = quiet();
  const result = await runRows({ rows, cwd: dir, logDir: dir, jobs: 3, graceMs: 300, ...out });
  assert.equal(result.ok, false);
  assert.deepEqual(result.rows.map((r) => r.state), ["stopped", "stopped", "failed", "queued"]);
  assert.equal(result.rows[2].exit, 3);
  assert.equal(fs.readFileSync(result.rows[2].log, "utf8"), "broken\n");
  assert.ok(out.lines.some((l) => l.includes("failed") && l.includes("log " + result.rows[2].log)), out.lines.join("\n"));
  for (const f of ["term.pid", "stubborn.pid"]) {
    const pid = Number(fs.readFileSync(path.join(dir, f), "utf8"));
    assert.equal(alive(pid), false, f + " child " + pid + " outlived the gate");
  }
  for (const row of result.rows.slice(0, 3)) assert.throws(() => process.kill(-row.pid, 0), { code: "ESRCH" });
  assert.equal(fs.existsSync(dir + "/queued-ran"), false);
});

test("a row that passed on this tree is not run again; a rerun after a failure runs only what did not pass", async (t) => {
  const { dir, work, env } = repo(t);
  const count = path.join(dir, "count");
  const flaky = path.join(dir, "flaky");
  const rows = ["echo x >> " + count, waitFor(count) + " && { [ -f " + flaky + " ] || { touch " + flaky + "; exit 1; }; }"];
  const run = async () => {
    const out = quiet();
    const result = await runRows({ rows, cwd: work, logDir: tmp(t), cache: gateCache(work, env), ...out });
    return { result, out: out.lines.join("\n") };
  };
  const first = await run();
  assert.deepEqual(first.result.rows.map((r) => r.state), ["passed", "failed"]);
  const second = await run();
  assert.deepEqual(second.result.rows.map((r) => r.state), ["hit", "passed"], second.out);
  assert.match(second.out, new RegExp("^already passed on tree " + git(work, "rev-parse", "HEAD^{tree}").slice(0, 12) + ": echo x >> \\S+$", "m"));
  const third = await run();
  assert.deepEqual(third.result.rows.map((r) => r.state), ["hit", "hit"]);
  assert.equal(third.result.ok, true);
  assert.equal(fs.readFileSync(count, "utf8"), "x\n");
});

test("the row stamp key covers the tree, the command and the toolchain", async (t) => {
  const { dir, work, env } = repo(t);
  const once = async (rows, e = env) => (await runRows({ rows, cwd: work, logDir: tmp(t), cache: gateCache(work, e), ...quiet() })).rows.map((r) => r.state);
  assert.deepEqual(await once(["true"]), ["passed"]);
  assert.deepEqual(await once(["true"]), ["hit"]);
  assert.deepEqual(await once(["true "]), ["passed"], "another command string");
  fs.writeFileSync(path.join(dir, "xcrun.out"), "a new simulator runtime\n");
  assert.deepEqual(await once(["true"]), ["passed"], "another runtime list");
  fs.writeFileSync(path.join(dir, "xcodebuild.out"), "Xcode 99\n");
  assert.deepEqual(await once(["true"]), ["passed"], "another Xcode");
  fs.writeFileSync(path.join(work, "a.txt"), "b\n");
  git(work, "commit", "-qam", "next");
  assert.deepEqual(await once(["true"]), ["passed"], "another tree");
  assert.deepEqual(await once(["true"]), ["hit"]);
  assert.deepEqual(await once(["true"], { ...env, PARENTODO_GATE_NO_CACHE: "1" }), ["passed"], "PARENTODO_GATE_NO_CACHE=1");
});

test("a tree with uncommitted changes never stamps and never hits", async (t) => {
  const { work, env } = repo(t);
  const once = async () => (await runRows({ rows: ["true"], cwd: work, logDir: tmp(t), cache: gateCache(work, env).off ? null : gateCache(work, env), ...quiet() })).rows[0].state;
  assert.deepEqual(gateCache(work, env).off, undefined);
  fs.writeFileSync(path.join(work, "a.txt"), "dirty\n");
  assert.equal(gateCache(work, env).off, "the tree has uncommitted changes");
  assert.equal(await once(), "passed");
  git(work, "checkout", "--", "a.txt");
  assert.equal(await once(), "passed", "the dirty run left no stamp");
  assert.equal(await once(), "hit");
  const rowEdits = await runRows({ rows: ["echo edit >> a.txt"], cwd: work, logDir: tmp(t), cache: gateCache(work, env), ...quiet() });
  assert.equal(rowEdits.rows[0].state, "passed");
  git(work, "checkout", "--", "a.txt");
  const again = await runRows({ rows: ["echo edit >> a.txt"], cwd: work, logDir: tmp(t), cache: gateCache(work, env), ...quiet() });
  assert.equal(again.rows[0].state, "passed", "a row that edited a tracked file left no stamp");
});

// The functions emulator suite's fixed waits fail beside local-build's unit pass, so diff-risk.js AFTER makes it wait.
const ORDER_ROWS = (dir) => [
  "touch " + dir + "/other.started; " + waitFor(dir + "/build.started"),
  "touch " + dir + "/build.started; " + waitFor(dir + "/other.started") + " && sleep 0.3 && touch " + dir + "/build.done",
  "[ -f " + dir + "/build.done ] || exit 9; touch " + dir + "/emulator.ran",
];

test("a row in the order waits for its awaited row to pass, while the other rows run beside that row", { timeout: 300000 }, async (t) => {
  const dir = tmp(t);
  const rows = ORDER_ROWS(dir);
  const out = quiet();
  const result = await runRows({ rows, after: { [rows[2]]: rows[1] }, cwd: dir, logDir: dir, ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed", "passed"], out.lines.join("\n"));
  assert.ok(result.rows[2].started >= result.rows[1].ended, "row 3 started before row 2 ended");
  assert.equal(out.lines.filter((l) => l === "[gate] 3 waits for row 2").length, 1, out.lines.join("\n"));
});

test("a waiting row ahead of its awaited row in the table does not hold the only job slot", { timeout: 300000 }, async (t) => {
  const dir = tmp(t);
  const rows = ["[ -f " + dir + "/build.done ] || exit 9", "sleep 0.2; touch " + dir + "/build.done"];
  const out = quiet();
  const result = await runRows({ rows, after: { [rows[0]]: rows[1] }, jobs: 1, cwd: dir, logDir: dir, ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"], out.lines.join("\n"));
});

test("when the awaited row fails, the waiting row never starts and is reported as not run", { timeout: 300000 }, async (t) => {
  const dir = tmp(t);
  const rows = ["sleep 0.3; exit 5", "touch " + dir + "/emulator.ran"];
  const result = await runRows({ rows, after: { [rows[1]]: rows[0] }, cwd: dir, logDir: dir, ...quiet() });
  assert.equal(result.ok, false);
  assert.deepEqual(result.rows.map((r) => r.state), ["failed", "queued"]);
  assert.equal(fs.existsSync(dir + "/emulator.ran"), false);
});

// Not red on the runner without the order: there the waiting row starts at once and passes. It guards against a
// waiting row that never starts because its awaited row never "passed" in this run.
test("a cache hit on the awaited row lets the waiting row start at once", { timeout: 300000 }, async (t) => {
  const { dir, work, env } = repo(t);
  await runRows({ rows: ["true"], cwd: work, logDir: tmp(t), cache: gateCache(work, env), ...quiet() });
  const rows = ["true", "echo ran >> " + dir + "/ran"];
  const result = await runRows({ rows, after: { [rows[1]]: rows[0] }, cwd: work, logDir: tmp(t), cache: gateCache(work, env), ...quiet() });
  assert.deepEqual(result.rows.map((r) => r.state), ["hit", "passed"]);
  assert.equal(fs.readFileSync(dir + "/ran", "utf8"), "ran\n");
});

test("an order that names a missing row, or waits in a cycle, is refused before any row starts", (t) => {
  const dir = tmp(t);
  const rows = ["touch " + dir + "/a", "touch " + dir + "/b"];
  const run = (after) => () => runRows({ rows, after, cwd: dir, logDir: dir, ...quiet() });
  assert.throws(run({ [rows[0]]: "scripts/verify/no-such-row.sh" }), /no-such-row\.sh.*not a row of this gate/);
  assert.throws(run({ "scripts/verify/no-such-row.sh": rows[0] }), /no-such-row\.sh.*not a row of this gate/);
  assert.throws(run({ [rows[0]]: rows[0] }), /waits for itself/);
  assert.throws(run({ [rows[0]]: rows[1], [rows[1]]: rows[0] }), /waits for itself/);
  assert.equal(fs.existsSync(dir + "/a") || fs.existsSync(dir + "/b"), false);
});

test("parsePlan reads an AFTER line as the order of the STEP line above it", () => {
  const plan = parsePlan("TIER=full\nSTEP=a\nSTEP=b\nAFTER=a\nSTEP=c\n");
  assert.deepEqual(plan.steps, ["a", "b", "c"]);
  assert.deepEqual(plan.after, { b: "a" });
  assert.throws(() => parsePlan("AFTER=a\nSTEP=a\n"), /AFTER line before any STEP/);
});

// The runner as run-merge-gate.sh starts it, in a process group of its own, so the test can kill that group.
function startRunner(t, dir, rows) {
  const script = path.join(dir, "run.js");
  fs.writeFileSync(script, "require(" + JSON.stringify(path.join(__dirname, "gate-runner")) + ").runRows(" +
    JSON.stringify({ rows, cwd: dir, logDir: dir, graceMs: 300 }) + ");\n");
  const runner = spawn(process.execPath, [script], { cwd: dir, detached: true, stdio: "ignore" });
  runner.unref();
  const groups = [];
  t.after(() => {
    for (const g of [runner.pid, ...groups]) {
      try {
        process.kill(-g, "SIGKILL");
      } catch {}
    }
  });
  return { runner, groups };
}
const watchersOf = (pgid) => spawnSync("ps", ["-axo", "pid=,command="], { encoding: "utf8" }).stdout.split("\n").filter((l) => l.includes("row-watcher " + pgid + " "));
const until = async (f, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) if (f()) return true;
  return f();
};

for (const [how, target] of [["the runner", (pid) => pid], ["the runner's process group", (pid) => -pid]]) {
  test("a SIGKILL of " + how + " stops every row's process group, after the grace period for a row that ignores TERM, and leaves no watcher", async (t) => {
    const dir = tmp(t);
    const { runner, groups } = startRunner(t, dir, [
      "echo $$ > " + dir + "/plain.pid; sleep 300",
      "trap '' TERM; echo $$ > " + dir + "/stubborn.pid; sleep 300",
    ]);
    const pids = ["plain.pid", "stubborn.pid"].map((f) => path.join(dir, f));
    assert.ok(await until(() => pids.every((f) => fs.existsSync(f) && fs.readFileSync(f, "utf8").trim()), 600000), "the rows never started");
    groups.push(...pids.map((f) => Number(fs.readFileSync(f, "utf8"))));
    process.kill(target(runner.pid), "SIGKILL");
    for (const g of groups) {
      assert.ok(await until(() => { try { process.kill(-g, 0); return false; } catch (e) { return e.code === "ESRCH"; } }, 600000), "row group " + g + " outlived its runner");
      assert.ok(await until(() => watchersOf(g).length === 0, 600000), "a watcher outlived its row: " + watchersOf(g).join(" | "));
    }
  });
}

test("a runner killed the moment a row starts still stops that row: no row runs before its watcher", async (t) => {
  const dir = tmp(t);
  const { groups } = startRunner(t, dir, ["echo $$ > " + dir + "/row.pid; kill -KILL $PPID; sleep 300"]);
  const pidFile = path.join(dir, "row.pid");
  assert.ok(await until(() => fs.existsSync(pidFile) && fs.readFileSync(pidFile, "utf8").trim(), 600000), "the row never started");
  const g = Number(fs.readFileSync(pidFile, "utf8"));
  groups.push(g);
  assert.ok(await until(() => { try { process.kill(-g, 0); return false; } catch (e) { return e.code === "ESRCH"; } }, 600000), "row group " + g + " outlived its runner");
});

test("a row that ends leaves no watcher", async (t) => {
  const dir = tmp(t);
  const result = await runRows({ rows: ["true", "exit 4"], cwd: dir, logDir: dir, ...quiet() });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "failed"]);
  for (const row of result.rows) assert.ok(await until(() => watchersOf(row.pid).length === 0, 600000), "row " + row.n + ": " + watchersOf(row.pid).join(" | "));
});
