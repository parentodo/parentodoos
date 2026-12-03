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

// Owner 2026-12-02: a failed combined run reran every file alone, a second full pass after one failure.
test("a combined failure reruns only the files its log names", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-named-rerun-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, "runs");
  fs.writeFileSync(path.join(root, "scripts", "one.test.js"), 'require("node:test")("one", () => require("node:assert").equal(1, 2));\n');
  fs.writeFileSync(path.join(root, "scripts", "two.test.js"), 'require("node:test")("two", () => require("node:assert").equal(3, 4));\n');
  fs.writeFileSync(path.join(root, "scripts", "passes.test.js"), 'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("passes", () => {});\n');
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; err() { :; }; record() { :; }',
    'warn() { echo "warn: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, RUNS_FILE: runs, TMPDIR: root, NODE_OPTIONS: "" }) });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length, 1, "a passing file was rerun alone");
  assert.match(result.stdout, /script tests failed: scripts\/one\.test\.js scripts\/two\.test\.js \(combined run log:/);
});

test("an unparsable combined log reruns every file alone", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-unparsable-log-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(path.join(root, "scripts", "one.test.js"), 'require("node:test")("one", () => require("node:assert").equal(1, 2));\n');
  fs.writeFileSync(path.join(root, "scripts", "two.test.js"), 'require("node:test")("two", () => require("node:assert").equal(3, 4));\n');
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; err() { :; }; record() { :; }',
    'warn() { echo "warn: $*"; }',
    `source "${checksScriptsPath}"`,
    'combined_limit="$(script_tests_timeout_seconds)"',
    'run_bounded() { if [ "$1" = "$combined_limit" ]; then return 137; fi; shift 2; "$@"; }',
    "check_script_tests",
  ].join("\n");
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, PARENTODO_CPU_ARCH: "arm64", TMPDIR: root, NODE_OPTIONS: "" }) });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /script tests failed: scripts\/one\.test\.js scripts\/two\.test\.js \(combined run log:/);
});

// A file that passes alone stays named, so a flaky neighbour is not silently dropped.
test("a file that passes alone is reported as failing only when run together", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-together-only-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));
  // Every file in one node --test run shares its parent process and its TMPDIR, so maker's marker exists only in the
  // combined run. victim polls briefly, because node may start the two files in either order.
  fs.writeFileSync(path.join(root, "scripts", "maker.test.js"), [
    'const fs = require("node:fs"), os = require("node:os"), path = require("node:path");',
    'fs.writeFileSync(path.join(os.tmpdir(), "together-" + process.ppid), "");',
    'require("node:test")("maker", () => {});',
    "",
  ].join("\n"));
  fs.writeFileSync(path.join(root, "scripts", "victim.test.js"), [
    'const fs = require("node:fs"), os = require("node:os"), path = require("node:path");',
    'require("node:test")("victim", async () => {',
    '  const marker = path.join(os.tmpdir(), "together-" + process.ppid);',
    '  const deadline = Date.now() + 2000;', // bound-ok: a poll window for the sibling file's marker, not a test deadline
    '  while (!fs.existsSync(marker) && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 20));',
    '  if (fs.existsSync(marker)) throw new Error("a sibling file ran in this run");',
    '});',
    "",
  ].join("\n"));
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; err() { :; }; record() { :; }',
    'warn() { echo "warn: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, TMPDIR: root, NODE_OPTIONS: "" }) });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /script tests failed: scripts\/victim\.test\.js \(only when run together\) \(combined run log:/);
});

// Node attributes a test registered in a required module to that module, which is not a discovered test file. A name
// the discovery does not know means the parse cannot say which files to rerun, so every file runs alone again.
test("a log naming a non-test module reruns every file alone", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-non-test-module-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, "runs");
  fs.writeFileSync(path.join(root, "scripts", "helper.js"), 'require("node:test")("helper-fails", () => require("node:assert").equal(1, 2));\n');
  fs.writeFileSync(path.join(root, "scripts", "uses-helper.test.js"), 'require("./helper.js");\nrequire("node:test")("uses-helper", () => {});\n');
  fs.writeFileSync(path.join(root, "scripts", "fails.test.js"), 'require("node:test")("fails", () => require("node:assert").equal(3, 4));\n');
  fs.writeFileSync(path.join(root, "scripts", "passes.test.js"), 'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("passes", () => {});\n');
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; err() { :; }; record() { :; }',
    'warn() { echo "warn: $*"; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
  ].join("\n");
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, RUNS_FILE: runs, TMPDIR: root, NODE_OPTIONS: "" }) });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length, 2, "the unknown name did not force a full rerun");
  assert.match(result.stdout, /script tests failed: scripts\/fails\.test\.js scripts\/uses-helper\.test\.js \(combined run log:/);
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

// Owner 2026-12-02: the gate takes the lane's stamp like a lane run (the overkill of re-running 4,500 harness tests
// on every landing). A changed tree still runs them, and a gate pass writes the stamp lane builds read.
test("MERGE_GATE=true trusts a matching stamp, and runs the set when the tree changed", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-stamp-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, ".git", "runs");
  const stamp = path.join(root, ".git", "parentodo-script-tests.stamp");
  const closure = path.join(root, ".git", "parentodo-script-tests.closure");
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
  assert.match(fs.readFileSync(stamp, "utf8"), /^[0-9a-f]{40}\n$/, "a passing lane run wrote no whole digest stamp");
  assert.ok(fs.existsSync(closure), "a passing lane run wrote no closure record");
  const record = fs.readFileSync(closure, "utf8");
  assert.match(record, /^base=/m);
  assert.match(record, /^base_tree=$/m);
  assert.match(record, /^head_tree=$/m);
  assert.match(record, /^tests=[0-9a-f]{40}$/m);
  assert.match(record, /^count=1$/m);
  assert.match(record, /^input=[0-9a-f]{40}$/m);

  const gate = run({ MERGE_GATE: "true" });
  assert.equal(count(), 1, "the merge gate did not trust the matching stamp: " + gate);
  assert.match(gate, /record: script_tests info true false skipped: inputs unchanged since the last pass none/);

  fs.writeFileSync(path.join(root, "scripts", "changed.js"), "module.exports = 0;\n");
  run({ MERGE_GATE: "true" });
  assert.equal(count(), 2, "a changed tree did not run the script tests");

  assert.ok(fs.existsSync(closure), "a passing merge gate run wrote no closure record");
  assert.match(run(), /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
  assert.equal(count(), 2, "a lane run did not use the stamp the merge gate wrote");
});

// The closure record is bound to the landing range: a record whose base is another range excuses nothing, even when
// its test list and digest match. It can stand alone when the bare stamp is gone.
test("a closure record from another landing range does not skip the script tests", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-closure-range-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, ".git", "runs");
  const record = path.join(root, ".git", "parentodo-script-tests.closure");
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
  const run = () => {
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, RUNS_FILE: runs }) });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  };
  const count = () => fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length;

  run();
  assert.equal(count(), 1);
  fs.rmSync(stamp);
  assert.match(run(), /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
  assert.equal(count(), 1, "a matching closure record did not stand in for the bare stamp");

  fs.writeFileSync(record, fs.readFileSync(record, "utf8").replace(/^base=.*$/m, "base=" + "0".repeat(40)));
  run();
  assert.equal(count(), 2, "a record from another landing base skipped the suite");
  assert.match(run(), /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
  assert.equal(count(), 2, "the passing run did not record its own landing range");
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
