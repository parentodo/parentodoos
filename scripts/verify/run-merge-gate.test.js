const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

const SCRIPTS = ["run-merge-gate.sh", "merge-gate.js", "gate-runner.js", "lib/changed-paths.js"];

function git(cwd, ...args) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(r.status, 0, "git " + args.join(" ") + "\n" + r.stderr);
  return r.stdout.trim();
}

// A lane one commit ahead of dev/build whose diff-risk.js puts every change in the full tier with the given rows,
// and orders them by after (a waiting row to the row it waits for).
function lane(t, rows, after = {}) {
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
  fs.writeFileSync(path.join(repo, "scripts/verify/diff-risk.js"), "const RANK = { docs: 0, design: 1, full: 2 };\nconst GATES = { docs: [], design: [], full: " + JSON.stringify(rows) + " };\nconst AFTER = " + JSON.stringify(after) + ";\nmodule.exports = { RANK, GATES, afterFor: (tier) => (tier === 'full' ? AFTER : {}), classify: (paths) => ({ tier: 'full', reasons: paths.map((p) => p + ': logic'), gate: GATES.full }) };\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "checkout", "-qb", "lane");
  fs.writeFileSync(path.join(repo, "change.js"), "1\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "change");
  return { dir, repo, env: sealedEnv({ TMPDIR: dir, PATH: bin + path.delimiter + process.env.PATH }) };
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
  assert.match(again.stdout, /cache hit: echo one \(digest [0-9a-f]{12}, passed /);
  assert.match(again.stdout, /cache hit: echo two \(digest [0-9a-f]{12}, passed /);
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
  for (let i = 0; i < 1200 && !(fs.existsSync(pidFile) && fs.readFileSync(pidFile, "utf8").trim()); i++) await new Promise((r) => setTimeout(r, 50));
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
