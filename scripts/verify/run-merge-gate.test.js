const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

for (const key of Object.keys(process.env)) if (key.startsWith("PARENTODO_GATE_")) delete process.env[key];

const SCRIPTS = ["run-merge-gate.sh", "merge-gate.js", "gate-runner.js", "check-stamps.js", "lib/changed-paths.js", "risk-tier.js"];

function git(cwd, ...args) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(r.status, 0, "git " + args.join(" ") + "\n" + r.stderr);
  return r.stdout.trim();
}

// A lane one commit ahead of dev/build. Its change is a file no tier rule knows, so it needs the full gate, and its
// diff-risk.js gives that gate the given rows and orders them by after (a waiting row to the row it waits for).
// baseTool: the text of the tier tool that dev/build holds, which then judges the lane in place of the real one.
// extra: more files of dev/build, as {path: text}, executable.
// functions: also give the lane a functions/ package and the deps check, with a fake npm that installs (true) or fails.
function lane(t, rows, after = {}, { functions, baseTool, extra = {} } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "run-merge-gate-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const bin = path.join(dir, "bin");
  fs.mkdirSync(bin);
  for (const tool of ["xcodebuild", "xcrun"]) fs.writeFileSync(path.join(bin, tool), "#!/bin/sh\necho " + tool + "\n", { mode: 0o755 });
  const repo = path.join(dir, "repo");
  fs.mkdirSync(path.join(repo, "scripts/verify/lib"), { recursive: true });
  git(dir, "init", "-q", "-b", "dev/build", repo);
  git(repo, "config", "user.email", "t@example.com");
  git(repo, "config", "user.name", "T");
  for (const f of SCRIPTS) fs.copyFileSync(path.join(__dirname, f), path.join(repo, "scripts/verify", f));
  fs.mkdirSync(path.join(repo, "scripts/review/lib"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "../review/lib/risk-tier.sh"), path.join(repo, "scripts/review/lib/risk-tier.sh"));
  if (baseTool !== undefined) fs.writeFileSync(path.join(repo, "scripts/verify/risk-tier.js"), baseTool);
  for (const [rel, body] of Object.entries(extra)) {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.writeFileSync(path.join(repo, rel), body, { mode: 0o755 });
  }
  if (functions !== undefined) {
    for (const f of ["scripts/verify/checks.d/50-functions-tests.sh", "scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/build/lib/proc-start.sh"]) {
      fs.mkdirSync(path.dirname(path.join(repo, f)), { recursive: true });
      fs.copyFileSync(path.join(__dirname, "../..", f), path.join(repo, f));
    }
    fs.mkdirSync(path.join(repo, "functions"));
    fs.writeFileSync(path.join(repo, "functions/package.json"), '{ "name": "functions" }\n');
    fs.writeFileSync(path.join(repo, "functions/package-lock.json"), '{ "lockfileVersion": 3 }\n');
    fs.writeFileSync(path.join(repo, ".gitignore"), "functions/node_modules\n");
    fs.mkdirSync(path.join(dir, "volume"));
    fs.writeFileSync(path.join(bin, "npm"), functions
      ? "#!/bin/sh\necho \"$*\" >> '" + path.join(dir, "npm-calls") + "'\nmkdir -p node_modules/firebase-admin && echo '{}' > node_modules/firebase-admin/package.json && cp package-lock.json node_modules/.package-lock.json\n"
      : "#!/bin/sh\necho 'npm error network'\nexit 1\n", { mode: 0o755 });
  }
  fs.writeFileSync(path.join(repo, "scripts/verify/diff-risk.js"), "const GATES = { design: [], full: " + JSON.stringify(rows) + " };\nconst AFTER = " + JSON.stringify(after) + ";\nmodule.exports = { GATES, afterFor: (kind) => (kind === 'full' ? AFTER : {}) };\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "checkout", "-qb", "lane");
  fs.writeFileSync(path.join(repo, "change.js"), "1\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "change");
  return { dir, repo, env: sealedEnv({ TMPDIR: dir, PATH: bin + path.delimiter + process.env.PATH, PARENTODO_BUILD_VOLUME_ROOT: path.join(dir, "volume") }) };
}

const gate = ({ repo, env }, extra = {}) => spawnSync("bash", ["scripts/verify/run-merge-gate.sh", "--base", "dev/build"], { cwd: repo, env: { ...env, ...extra }, encoding: "utf8" });
const stamp = (repo) => git(repo, "for-each-ref", "--format=%(refname)", "refs/gates/");

test("every row passing records the full gate stamp for HEAD's tree and prints the log dir and a timing table", (t) => {
  const l = lane(t, ["echo one", "echo two"]);
  const r = gate(l);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(stamp(l.repo), "refs/gates/full/" + git(l.repo, "rev-parse", "HEAD^{tree}"));
  const logDir = /\[gate\] logs: (\S+)/.exec(r.stdout)[1];
  assert.deepEqual(fs.readdirSync(logDir).map((f) => fs.readFileSync(path.join(logDir, f), "utf8")).sort(), ["one\n", "two\n"]);
  assert.match(r.stdout, /\[gate\] 1 +passed +\d+\.\ds +0 +echo one/);
  assert.match(r.stdout, /\[gate\] 2 +passed +\d+\.\ds +0 +echo two/);
  const again = gate(l);
  assert.equal(again.status, 0, again.stdout + again.stderr);
  const tree = git(l.repo, "rev-parse", "HEAD^{tree}").slice(0, 12);
  assert.match(again.stdout, new RegExp("^already passed on tree " + tree + ": echo one$", "m"));
  assert.match(again.stdout, new RegExp("^already passed on tree " + tree + ": echo two$", "m"));
});

// Review r2 of doc-line-cite-checks: a lane that adds a cites-at marker takes its doc out of the drift check, so the
// gate log names it.
test("the gate log prints a DOC_LINE_POLICY line for a cites-at marker the lane adds", (t) => {
  const l = lane(t, ["echo one"]);
  fs.mkdirSync(path.join(l.repo, "scripts/verify/lib"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "check-doc-line-cites.js"), path.join(l.repo, "scripts/verify/check-doc-line-cites.js"));
  fs.copyFileSync(path.join(__dirname, "lib", "landing-base.js"), path.join(l.repo, "scripts/verify/lib/landing-base.js"));
  const base = git(l.repo, "rev-parse", "dev/build");
  fs.mkdirSync(path.join(l.repo, "docs/research"), { recursive: true });
  fs.writeFileSync(path.join(l.repo, "docs/research/2026-01-01-snap.md"), "<!-- cites-at: " + base + " -->\nsee change.js\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "pin a snapshot");
  const r = gate(l);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^run-merge-gate: DOC_LINE_POLICY: docs\/research\/2026-01-01-snap\.md adds cites-at [0-9a-f]{40}, /m);
});

test("a failing row writes no stamp and names the row and its log", (t) => {
  const l = lane(t, ["echo fine", "echo nope; exit 4"]);
  const r = gate(l);
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.equal(stamp(l.repo), "");
  const log = /row failed: echo nope; exit 4 \(log (\S+)\)/.exec(r.stderr);
  assert.ok(log, r.stderr);
  assert.equal(fs.readFileSync(log[1], "utf8"), "nope\n");
});

// A fresh worktree has no functions/node_modules. The preflight row refused it with exit 2, but only after the rows
// before it had run for about 10 minutes (2026-11-26 ledger).
test("a tree whose functions dependencies cannot be installed is refused before any row runs, with the fix", (t) => {
  const l = lane(t, ["touch ran"], {}, { functions: false });
  const r = gate(l);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /npm error network\nFUNCTIONS:NODE_MODULES_MISSING: npm ci could not install.*Fix: /);
  assert.match(r.stderr, /run-merge-gate: no row ran, because the functions dependencies are not installed/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.equal(stamp(l.repo), "");
});

test("a tree without functions/node_modules gets the dependencies installed once and linked before the rows run", (t) => {
  const l = lane(t, ["test -f functions/node_modules/firebase-admin/package.json && touch ran"], {}, { functions: true });
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
  assert.ok(fs.lstatSync(path.join(l.repo, "functions/node_modules")).isSymbolicLink());
  fs.unlinkSync(path.join(l.repo, "functions/node_modules"));
  fs.rmSync(path.join(l.repo, "ran"));
  const again = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(again.status, 0, again.stdout + again.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
  assert.equal(fs.readFileSync(path.join(l.dir, "npm-calls"), "utf8").trim().split("\n").length, 1, "the installed copy is linked again, not installed again");
});

// A lane that ran the gate once keeps its link. When git merge dev/build then brings a new package-lock.json, the link
// still pointed at the old lock's install, and the gate stamped the new tree on the old deps (review of 7bb837d3).
test("a package-lock.json change relinks the dependencies to that lock's install before the rows run", (t) => {
  const l = lane(t, ["cp functions/node_modules/.package-lock.json ../used-lock"], {}, { functions: true });
  const first = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(first.status, 0, first.stdout + first.stderr);
  const oldTarget = fs.readlinkSync(path.join(l.repo, "functions/node_modules"));
  fs.writeFileSync(path.join(l.repo, "functions/package-lock.json"), '{ "lockfileVersion": 3, "bumped": true }\n');
  git(l.repo, "commit", "-qam", "bump the lock");
  const second = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.notEqual(fs.readlinkSync(path.join(l.repo, "functions/node_modules")), oldTarget, "the link still points at the old lock's install");
  assert.equal(fs.readFileSync(path.join(l.dir, "used-lock"), "utf8"), '{ "lockfileVersion": 3, "bumped": true }\n', "the row ran on the old lock's deps");
  assert.equal(fs.readFileSync(path.join(l.dir, "npm-calls"), "utf8").trim().split("\n").length, 2, "each lock is installed once");
});

// An exported PARENTODO_CHECK_ROOT (another lane's shell) made --link link that other tree (review of 7bb837d3).
test("an exported PARENTODO_CHECK_ROOT does not redirect the dependency link away from the gated tree", (t) => {
  const l = lane(t, ["test -f functions/node_modules/firebase-admin/package.json && touch ran"], {}, { functions: true });
  const other = fs.mkdtempSync(path.join(os.tmpdir(), "run-merge-gate-other-"));
  t.after(() => fs.rmSync(other, { recursive: true, force: true }));
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1", PARENTODO_CHECK_ROOT: other });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
});

// A real functions/node_modules made by npm ci (the old Fix text) stayed in use after git merge dev/build bumped the
// lock, and the gate stamped the new tree on the old deps (review of 4f47cdc9, finding 2).
test("a real functions/node_modules folder installed for another package-lock.json is refused before any row runs", (t) => {
  const l = lane(t, ["touch ran"], {}, { functions: true });
  const versions = (v) => JSON.stringify({ lockfileVersion: 3, packages: { "": {}, "node_modules/firebase-admin": { version: v } } }) + "\n";
  fs.writeFileSync(path.join(l.repo, "functions/package-lock.json"), versions("2.0.0"));
  git(l.repo, "commit", "-qam", "bump firebase-admin");
  const modules = path.join(l.repo, "functions/node_modules");
  fs.mkdirSync(path.join(modules, "firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(modules, "firebase-admin/package.json"), "{}\n");
  fs.writeFileSync(path.join(modules, ".package-lock.json"), versions("1.0.0"));
  const stale = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(stale.status, 2, stale.stdout + stale.stderr);
  assert.match(stale.stderr, /FUNCTIONS:NODE_MODULES_STALE: functions\/node_modules is a folder installed for another package-lock\.json.*Fix: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.ok(fs.existsSync(path.join(modules, "firebase-admin/package.json")), "the folder was deleted");
  fs.writeFileSync(path.join(modules, ".package-lock.json"), versions("2.0.0"));
  const current = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(current.status, 0, current.stdout + current.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
  assert.equal(fs.lstatSync(modules).isSymbolicLink(), false, "a current real folder is used as it is");
});

const npmCalls = (l) => (fs.existsSync(path.join(l.dir, "npm-calls")) ? fs.readFileSync(path.join(l.dir, "npm-calls"), "utf8").trim().split("\n").length : 0);
// signal: a test's t.signal, so a run that waits forever is killed when the test times out, and fails it.
function link(l, volume, signal) {
  return new Promise((resolve) => {
    const child = spawn("bash", ["scripts/verify/checks.d/50-functions-tests.sh", "--link"], { cwd: l.repo, env: { ...l.env, PARENTODO_BUILD_VOLUME_ROOT: volume }, signal });
    child.on("error", () => {});
    let stderr = "";
    child.stderr.on("data", (chunk) => { stderr += chunk; });
    child.on("close", (code) => resolve({ code, stderr }));
  });
}

// Two gates that start together on one lock both installed. In the window between a run's "not installed" check and
// its rm -rf of the broken cache, the other run's fresh copy could be deleted under its link (review of 4f47cdc9).
test("two --link runs at once for the same package-lock.json install once and both link that copy", async (t) => {
  const a = lane(t, [], {}, { functions: true });
  const b = lane(t, [], {}, { functions: true });
  for (const l of [a, b]) {
    const npm = path.join(l.dir, "bin/npm");
    fs.writeFileSync(npm, fs.readFileSync(npm, "utf8").replace("#!/bin/sh\n", "#!/bin/sh\nsleep 2\n"));
  }
  const volume = path.join(a.dir, "volume");
  const runs = await Promise.all([link(a, volume), link(b, volume)]);
  for (const r of runs) assert.equal(r.code, 0, r.stderr);
  assert.equal(npmCalls(a) + npmCalls(b), 1, "both runs installed");
  const target = fs.readlinkSync(path.join(a.repo, "functions/node_modules"));
  assert.equal(fs.readlinkSync(path.join(b.repo, "functions/node_modules")), target);
  assert.ok(fs.existsSync(path.join(target, "firebase-admin/package.json")), "the linked copy is not installed");
});

// The key hashed package.json and package-lock.json joined, so bytes moved from one file to the other kept the key.
test("the install key tells apart two trees whose package.json and package-lock.json differ but join to the same bytes", async (t) => {
  const a = lane(t, [], {}, { functions: true });
  const b = lane(t, [], {}, { functions: true });
  fs.writeFileSync(path.join(b.repo, "functions/package.json"), '{ "name": "functions" }\n{');
  fs.writeFileSync(path.join(b.repo, "functions/package-lock.json"), ' "lockfileVersion": 3 }\n');
  const volume = path.join(a.dir, "volume");
  for (const l of [a, b]) { const r = await link(l, volume); assert.equal(r.code, 0, r.stderr); }
  assert.notEqual(fs.readlinkSync(path.join(a.repo, "functions/node_modules")), fs.readlinkSync(path.join(b.repo, "functions/node_modules")));
  assert.equal(npmCalls(a) + npmCalls(b), 2);
});

// A holder killed with SIGKILL leaves its lock. Two waiters both saw the dead pid and both removed the lock, so one
// removed the other's fresh lock and both installed (review of 2e8c8d06, 4 of 15 loops).
// Any lock, reap or grave entry next to the cache.
const lockFiles = (lock) => fs.readdirSync(path.dirname(lock)).filter((f) => f.includes(".lock"));
async function deadLockLanes(t) {
  const lanes = [lane(t, [], {}, { functions: true }), lane(t, [], {}, { functions: true }), lane(t, [], {}, { functions: true })];
  for (const l of lanes) {
    const npm = path.join(l.dir, "bin/npm");
    fs.writeFileSync(npm, fs.readFileSync(npm, "utf8").replace("#!/bin/sh\n", "#!/bin/sh\nsleep 1\n"));
  }
  const volume = path.join(lanes[0].dir, "volume");
  const first = await link(lanes[0], volume);
  assert.equal(first.code, 0, first.stderr);
  const cache = path.dirname(fs.readlinkSync(path.join(lanes[0].repo, "functions/node_modules")));
  for (const l of lanes) fs.rmSync(path.join(l.dir, "npm-calls"), { force: true });
  return { lanes, volume, cache, lock: cache + ".lock" };
}

test("waiters that find a dead holder's lock install once between them", async (t) => {
  const { lanes, volume, cache, lock } = await deadLockLanes(t);
  const dead = spawnSync("true").pid;
  for (let loop = 0; loop < 10; loop += 1) {
    fs.rmSync(cache, { recursive: true, force: true });
    fs.mkdirSync(lock);
    fs.writeFileSync(path.join(lock, "owner"), `${dead} Thu Jan  1 00:00:00 1970\n`);
    const runs = await Promise.all(lanes.map((l) => link(l, volume)));
    for (const r of runs) assert.equal(r.code, 0, r.stderr);
    assert.equal(lanes.reduce((sum, l) => sum + npmCalls(l), 0), loop + 1, `loop ${loop}: more than one run installed`);
    assert.deepEqual(lockFiles(lock), [], "a lock was left behind");
    for (const l of lanes) assert.ok(fs.existsSync(path.join(l.repo, "functions/node_modules/firebase-admin/package.json")), "a link dangles");
  }
});

// A lock whose pid a new process took looks alive to kill -0, and the waiter waited for that process forever.
test("a lock whose pid now names another process is taken over, not waited for", { timeout: 600000 }, async (t) => {
  const { lanes, volume, cache, lock } = await deadLockLanes(t);
  const other = spawn("sleep", ["600"], { stdio: "ignore" });
  t.after(() => other.kill("SIGKILL"));
  fs.rmSync(cache, { recursive: true, force: true });
  fs.mkdirSync(lock);
  fs.writeFileSync(path.join(lock, "owner"), `${other.pid} Thu Jan  1 00:00:00 1970\n`);
  const r = await link(lanes[1], volume, t.signal);
  assert.equal(r.code, 0, r.stderr);
  assert.equal(npmCalls(lanes[1]), 1);
  assert.deepEqual(lockFiles(lock), [], "the lock was left behind");
});

test("a dirty tree is refused before any row runs", (t) => {
  const l = lane(t, ["touch ran"]);
  fs.writeFileSync(path.join(l.repo, "change.js"), "2\n");
  const r = gate(l);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /uncommitted changes/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
});

test("a row that commits leaves no tier stamp, with the row cache off too", (t) => {
  const l = lane(t, ["echo more >> change.js && git commit -qam more"]);
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stderr, /HEAD or a tracked file changed while the gate ran/);
  assert.equal(stamp(l.repo), "");
});

test("gate-runner.js run directly on a dirty tree refuses and runs nothing", (t) => {
  const l = lane(t, ["touch ran"]);
  fs.writeFileSync(path.join(l.repo, "change.js"), "2\n");
  const r = spawnSync("node", ["scripts/verify/gate-runner.js", "--base", "dev/build"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.equal(stamp(l.repo), "");
});

test("PARENTODO_GATE_JOBS=1 runs the rows one after another", (t) => {
  const l = lane(t, [1, 2].map(() => "echo start >> ../seq; sleep 0.2; echo end >> ../seq"));
  const r = gate(l, { PARENTODO_GATE_JOBS: "1", PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.readFileSync(path.join(l.dir, "seq"), "utf8"), "start\nend\nstart\nend\n");
});

test("Ctrl-C stops every row's process group and writes no stamp", async (t) => {
  const l = lane(t, ["sleep 300 & echo $! > ../child.pid; wait"]);
  const child = spawn("bash", ["scripts/verify/run-merge-gate.sh"], { cwd: l.repo, env: l.env, stdio: "ignore" });
  const pidFile = path.join(l.dir, "child.pid");
  for (let i = 0; i < 6000 && !(fs.existsSync(pidFile) && fs.readFileSync(pidFile, "utf8").trim()); i++) await new Promise((r) => setTimeout(r, 50));
  const sleeper = Number(fs.readFileSync(pidFile, "utf8"));
  child.kill("SIGINT");
  const code = await new Promise((r) => child.on("exit", (c) => r(c)));
  assert.equal(code, 130);
  assert.throws(() => process.kill(sleeper, 0), { code: "ESRCH" });
  assert.equal(stamp(l.repo), "");
});

test("a plan whose order names a missing row is refused before any row runs", (t) => {
  const l = lane(t, ["touch ran"], { "touch ran": "no-such-row" });
  const r = gate(l);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /'no-such-row', which is not a row of this gate/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.equal(stamp(l.repo), "");
});

test("a row the plan orders after another starts only once that row has passed", (t) => {
  const rows = ["sleep 0.3; touch ../build.done", "[ -f ../build.done ] || exit 9", "echo beside"];
  const l = lane(t, rows, { [rows[1]]: rows[0] });
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^\[gate\] 2 waits for row 1$/m);
  assert.ok(r.stdout.indexOf("[gate] start   3/3") < r.stdout.indexOf("[gate] passed  1/3"), "row 3 waited too:\n" + r.stdout);
});

// The next two tests write no stamp by hand: the gate records it, and MERGE-GATE then looks it up by the same name.
const shortPlan = (rows) => "console.log(" + JSON.stringify(["TIER=T1", "TOKENS=tests", "REASON=Only tests changed (change.js).", "GATE=t1", "ACCEPTS=t1,t2,full", "RECEIPT=self", ...rows.map((row) => "STEP=" + row), "HIT=change.js script-test"].join("\n")) + ");\n";
const mergeGate = (l) => spawnSync("node", ["scripts/verify/merge-gate.js", "--all"], { cwd: l.repo, env: l.env, encoding: "utf8" });

test("a short gate records its stamp under the tree and the base, and the landing merge then passes MERGE-GATE", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortPlan(["echo short-row"]) });
  const base = git(l.repo, "rev-parse", "dev/build");
  const r = gate(l);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^run-merge-gate: tier=T1 gate=t1 base=[0-9a-f]{12}: Only tests changed/m);
  assert.match(r.stdout, /\[gate\] 1 +passed .* echo short-row/);
  assert.doesNotMatch(r.stdout, /full-row/);
  const ref = "refs/gates/t1/" + git(l.repo, "rev-parse", "HEAD^{tree}") + "/" + base;
  assert.equal(stamp(l.repo), ref);
  git(l.repo, "update-ref", "refs/remotes/origin/dev/build", base);
  git(l.repo, "checkout", "-q", "dev/build");
  git(l.repo, "merge", "-q", "--no-ff", "-m", "Merge lane", "lane");
  const landed = mergeGate(l);
  assert.equal(landed.status, 0, landed.stderr);
  git(l.repo, "update-ref", "-d", ref);
  const bare = mergeGate(l);
  assert.equal(bare.status, 1, "without the stamp the same merge is refused");
  assert.match(bare.stderr, /^MERGE-GATE: merge \w+ into dev\/build is T1 and needs the t1 gate: /);
});

// Owner decision D2. Row A of the t0 gate runs every check, MERGE-GATE among them (the stub below is that check), on
// a dev/build that has the commit and not yet its stamp.
test("a direct docs commit on dev/build gets its t0 stamp from the gate, although the gate's own row runs MERGE-GATE", (t) => {
  const l = lane(t, [], {}, { extra: { "scripts/verify/run-checks.sh": "#!/bin/bash\nexec node scripts/verify/merge-gate.js --all\n" } });
  const base = git(l.repo, "rev-parse", "dev/build");
  git(l.repo, "update-ref", "refs/remotes/origin/dev/build", base);
  git(l.repo, "checkout", "-q", "dev/build");
  fs.mkdirSync(path.join(l.repo, "docs"));
  fs.writeFileSync(path.join(l.repo, "docs/note.md"), "a note\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "docs: a direct note");
  const before = mergeGate(l);
  assert.equal(before.status, 1);
  assert.match(before.stderr, /^MERGE-GATE: commits on dev\/build that came in without a merge .* is T0 and needs the t0 gate: Only docs changed \(docs\/note\.md\)/);
  const r = spawnSync("bash", ["scripts/verify/run-merge-gate.sh", "--base", "HEAD~1"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /\[gate\] 1 +passed .* PARENTODO_GATE_ROW=1 scripts\/verify\/run-checks\.sh --all/);
  assert.equal(stamp(l.repo), "refs/gates/t0/" + git(l.repo, "rev-parse", "HEAD^{tree}") + "/" + base);
  const after = mergeGate(l);
  assert.equal(after.status, 0, after.stderr);
});

test("the gate refuses a base that is not part of HEAD: base..HEAD would not be what lands", (t) => {
  const l = lane(t, ["echo one"]);
  git(l.repo, "checkout", "-q", "dev/build");
  fs.writeFileSync(path.join(l.repo, "moved.js"), "1\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "dev/build moved");
  git(l.repo, "checkout", "-q", "lane");
  const r = gate(l);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /^MERGE-GATE: dev\/build is not part of HEAD, .* Fix: git merge dev\/build, then rerun\.$/m);
  assert.equal(stamp(l.repo), "");
});
