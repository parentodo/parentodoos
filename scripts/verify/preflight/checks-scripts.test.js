const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../../build/lib/test-env");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const checksScriptsPath = path.join(__dirname, "checks-scripts.sh");

// The imac refused setup.test.js, git-hooks.test.js and build-slot.test.js at the fixed 120 s, a rerun that follows a
// failed concurrent run: both limits follow the CPU architecture like the unit pass limit (unit-timeout.sh).
test("the whole run gets 6000 s on Intel and 3000 s on Apple silicon, and a file that times out alone 1200 s and 600 s", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-file-limit-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(path.join(root, "scripts", "slow.test.js"), 'require("node:test")("slow", () => {});\n');
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { :; }',
    'record() { echo "record: $*"; }',
    `source "${checksScriptsPath}"`,
    // Every run times out, so the files run again one at a time and each one is refused as a timeout.
    // Its output goes to /dev/null there, so it notes the limit in a file.
    'run_bounded() { echo "limit: $1" >> "$LIMITS"; return 137; }',
    "check_script_tests",
  ].join("\n");
  for (const [arch, whole, limit] of [["x86_64", "6000", "1200"], ["arm64", "3000", "600"]]) {
    const limits = path.join(root, `limits-${arch}`);
    const env = sealedEnv({ REPO_TOPLEVEL: root, PARENTODO_CPU_ARCH: arch, LIMITS: limits });
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(limits, "utf8"), `limit: ${whole}\nlimit: ${limit}\n`, arch);
    assert.match(result.stdout, new RegExp(`record: script_tests refuse false false script tests failed: scripts/slow\\.test\\.js \\(timeout ${limit}s\\) manual`), arch);
  }
});

test("a failed combined script test run keeps its output and names the log", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-failing-log-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(
    path.join(root, "scripts", "fails.test.js"),
    'require("node:test")("kept-in-the-log", () => require("node:assert").equal(1, 2));\n',
  );
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; err() { :; }; record() { :; }',
    'warn() { echo "warn: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const env = sealedEnv({ REPO_TOPLEVEL: root });
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env });
  assert.equal(result.status, 0, result.stderr);
  const log = result.stdout.match(/combined run log: (\S+)\)/);
  assert.ok(log, result.stdout);
  t.after(() => fs.rmSync(log[1], { force: true }));
  assert.match(fs.readFileSync(log[1], "utf8"), /kept-in-the-log/);
});

// Ledger 129 and review r1 of timeouts-followups: a fixture that leaves the test file's process group (local-build.sh in
// a new session) outlived its file when the per-file limit killed that group, because only the file's own t.after knew it.
// The runner now sweeps every process whose command line names the run's own TMPDIR, after the run ends either way.
function leakRun(t, body) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-leak-run-"));
  const mark = "leak-mark-" + path.basename(root);
  const pidsFile = path.join(root, "pids");
  const pathless = () => (fs.existsSync(pidsFile) ? fs.readFileSync(pidsFile, "utf8").split("\n").filter(Boolean) : []);
  t.after(() => {
    for (const pid of pathless()) spawnSync("kill", ["-KILL", pid]);
    spawnSync("pkill", ["-KILL", "-f", mark]);
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(path.join(os.tmpdir(), "hold-" + mark + ".sh"), { force: true });
  });
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(path.join(root, "scripts", "leak.test.js"), [
    'const { spawn } = require("node:child_process");',
    'const fs = require("node:fs");',
    'const os = require("node:os");',
    'const path = require("node:path");',
    'require("node:test")("leak", async () => {',
    '  const hold = path.join(os.tmpdir(), "hold-" + process.env.LEAK_MARK + ".sh");',
    '  fs.writeFileSync(hold, [',
    '    // Pathless, as the unit-pass watchdog is: neither command line names the TMPDIR (review r2).',
    '    "/bin/sleep 3600 >/dev/null 2>&1 & echo $! >> \\"$LEAK_PIDS\\"",',
    '    // In a group of its own, found only as a descendant.',
    '    "perl -e \'setpgrp(0, 0); exec \\"/bin/sleep\\", \\"3600\\"\' >/dev/null 2>&1 & echo $! >> \\"$LEAK_PIDS\\"",',
    '    "while :; do /bin/sleep 1; done",',
    '    "",',
    '  ].join("\\n"));',
    '  spawn("bash", [hold, process.env.LEAK_MARK, "own-session"], { detached: true, stdio: "ignore" }).unref();',
    '  spawn("bash", [hold, process.env.LEAK_MARK, "same-group"], { stdio: "ignore" }).unref();',
    body,
    '});',
    "",
  ].join("\n"));
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { :; }; record() { :; }',
    `source "${checksScriptsPath}"`,
    "script_tests_timeout_seconds() { echo 3; }",
    "script_test_file_timeout_seconds() { echo 3; }",
    "check_script_tests",
  ].join("\n");
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, LEAK_MARK: mark, LEAK_PIDS: pidsFile }) });
  assert.equal(result.status, 0, result.stderr);
  spawnSync("/bin/sleep", ["1"]);
  // The combined run and, when it fails, the per-file rerun each start two hold scripts of two pathless sleeps.
  assert.ok(pathless().length >= 4, "each hold script records its two pathless sleeps");
  const alive = pathless().filter((pid) => spawnSync("kill", ["-0", pid]).status === 0);
  return [spawnSync("pgrep", ["-fl", mark], { encoding: "utf8" }).stdout.trim(), ...alive.map((pid) => `pathless sleep ${pid} alive`)].filter(Boolean).join("\n");
}

// Review r2: the pathless sleeps stand for the unit-pass watchdog's /bin/sleep 3600, whose command line does not name
// the TMPDIR; the sweep reaches them through the group and the descendants of the hold scripts it does match.
test("a script-test file killed at its limit leaves no process it started, in its group or in a new session", (t) => {
  assert.equal(leakRun(t, "  await new Promise(() => {});"), "");
});

test("a script-test file that ends leaves no process it started, in its group or in a new session", (t) => {
  assert.equal(leakRun(t, "  await new Promise((resolve) => setTimeout(resolve, 200));"), "");
});

// gate-runner.js and local-build.sh --gate give the merge gate MERGE_GATE=true. A stamp is a file its own user can
// write, so the gate runs the script tests over a matching one, and its pass still writes the stamp lane builds read.
test("MERGE_GATE=true runs the script tests over a matching stamp and still writes the stamp", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-stamp-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, ".git", "runs");
  const stamp = path.join(root, ".git", "parentodo-script-tests.stamp");
  fs.writeFileSync(
    path.join(root, "scripts", "counted.test.js"),
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n',
  );
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { :; }',
    'record() { echo "record: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const run = (extra = {}) => {
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, RUNS_FILE: runs, ...extra }) });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  };
  const count = () => fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length;

  run();
  assert.equal(count(), 1);
  assert.ok(fs.existsSync(stamp), "a passing lane run wrote no stamp");

  const gate = run({ MERGE_GATE: "true" });
  assert.equal(count(), 2, "the merge gate read the script test stamp: " + gate);
  assert.match(gate, /record: script_tests warn true false 1 script test files pass none/);

  fs.rmSync(stamp);
  run({ MERGE_GATE: "true" });
  assert.equal(count(), 3);
  assert.ok(fs.existsSync(stamp), "a passing merge gate run wrote no stamp");

  assert.match(run(), /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
  assert.equal(count(), 3, "a lane run did not use the stamp the merge gate wrote");
});

// Pre-review attack of gate-no-stamp: preflight inherits MERGE_GATE=true from local-build.sh --gate, and a script test
// that drives a real git hook (arch-hooks-e2e.test.js) would then take the gate path of what the hook runs, such as the
// fresh architecture checker build of check 11. A test that wants the gate path sets MERGE_GATE itself.
test("the script tests run without the MERGE_GATE of the preflight that starts them", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-env-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(
    path.join(root, "scripts", "gate-env.test.js"),
    'require("node:test")("no MERGE_GATE", () => require("node:assert").equal(process.env.MERGE_GATE, undefined));\n',
  );
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { echo "err: $*"; }',
    'record() { echo "record: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, MERGE_GATE: "true" }) });
  assert.match(result.stdout, /record: script_tests warn true false 1 script test files pass none/, result.stdout + result.stderr);
});

// Owner 2026-12-01: two people (an engineer and a designer whose agent writes app and docs code) do not need the gate
// to re-run the harness self-tests on every landing. The gate trusts a matching stamp when the landing cannot change
// the machinery those tests judge. Architecture checks still run in their own rows, and a stamp is writable, so a
// harness change before the base always runs the whole set.
function landingFixture(t, { changed, mutate, ref = "dev/build" }) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-trust-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => {
    const result = spawnSync("git", ["-c", "user.email=t@t", "-c", "user.name=t", "-c", "commit.gpgsign=false", ...args], { cwd: root, encoding: "utf8", env: sealedEnv() });
    assert.equal(result.status, 0, args.join(" ") + ": " + result.stderr);
    return result.stdout;
  };
  git("init", "-q", "-b", "main");
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(path.join(root, "scripts", "counted.test.js"), 'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n');
  fs.mkdirSync(path.join(root, "tools"), { recursive: true });
  fs.writeFileSync(path.join(root, "scripts", "other.js"), "module.exports = 1;\n");
  fs.writeFileSync(path.join(root, "tools", "moved.js"), "module.exports = 2;\n");
  git("add", "-A");
  git("commit", "-qm", "base");
  if (ref) git("update-ref", `refs/heads/${ref}`, "HEAD");
  git("checkout", "-q", "-b", "lane");
  if (changed) {
    fs.mkdirSync(path.dirname(path.join(root, changed)), { recursive: true });
    fs.writeFileSync(path.join(root, changed), "struct Changed {}\n");
    git("add", "-A");
    git("commit", "-qm", "the lane changes " + changed);
  }
  if (mutate) {
    mutate({ root, git });
    git("add", "-A");
    git("commit", "-qm", "the lane mutation");
  }
  const runs = path.join(root, ".git", "runs");
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { :; }',
    'record() { echo "record: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const run = (extra = {}) => {
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, RUNS_FILE: runs, ...extra }) });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  };
  const count = () => (fs.existsSync(runs) ? fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length : 0);
  return { root, run, count };
}

test("MERGE_GATE trusts a matching stamp when the landing changes no harness file", (t) => {
  const f = landingFixture(t, { changed: "parentodo-ios/Parentodo/Sources/Models/Changed.swift" });
  f.run();
  assert.equal(f.count(), 1);
  const gate = f.run({ MERGE_GATE: "true" });
  assert.equal(f.count(), 1, "the gate re-ran the script tests over a matching stamp: " + gate);
  assert.match(gate, /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
});

test("MERGE_GATE runs the script tests when the landing changes a harness file before the base", (t) => {
  const f = landingFixture(t, { changed: "scripts/x.js" });
  f.run();
  const gate = f.run({ MERGE_GATE: "true" });
  assert.equal(f.count(), 2, "a harness change ran no script test: " + gate);
  assert.match(gate, /record: script_tests warn true false 1 script test files pass none/);
});

test("MERGE_GATE runs the script tests when no landing base can be found", (t) => {
  const f = landingFixture(t, { changed: "parentodo-ios/Parentodo/Sources/Models/Changed.swift", ref: null });
  f.run();
  const gate = f.run({ MERGE_GATE: "true" });
  assert.equal(f.count(), 2, "an unknown base skipped the script tests: " + gate);
});

// Review 1 of the stamp trust: the digest leaves out most of parentodo-ios/ParentodoTests, and check-test-hygiene and
// check-test-no-skip read that whole tree, so a test-only landing must run the set.
test("MERGE_GATE runs the script tests when the landing changes ParentodoTests or ParentodoUITests", (t) => {
  for (const changed of ["parentodo-ios/ParentodoTests/Foo.swift", "parentodo-ios/ParentodoUITests/U.swift"]) {
    const f = landingFixture(t, { changed });
    f.run();
    const gate = f.run({ MERGE_GATE: "true" });
    assert.equal(f.count(), 2, changed + " skipped the script tests: " + gate);
  }
});

test("MERGE_GATE runs the script tests when a rename, a deletion or a nested AGENTS.md touches the harness", (t) => {
  const mutations = [
    ["rename into the harness", ({ git }) => git("mv", "tools/moved.js", "scripts/moved.js")],
    ["rename out of the harness", ({ git }) => git("mv", "scripts/other.js", "tools/other-moved.js")],
    ["deleted harness file", ({ git }) => git("rm", "-q", "scripts/other.js")],
    ["nested AGENTS.md", ({ root }) => {
      fs.mkdirSync(path.join(root, "docs", "sub"), { recursive: true });
      fs.writeFileSync(path.join(root, "docs", "sub", "AGENTS.md"), "# policy\n");
    }],
  ];
  for (const [name, mutate] of mutations) {
    const f = landingFixture(t, { mutate });
    f.run();
    const gate = f.run({ MERGE_GATE: "true" });
    assert.equal(f.count(), 2, name + " skipped the script tests: " + gate);
  }
});
