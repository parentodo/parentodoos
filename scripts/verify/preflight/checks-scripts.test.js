const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const checksScriptsPath = path.join(__dirname, "checks-scripts.sh");

// The imac refused setup.test.js, git-hooks.test.js and build-slot.test.js at the fixed 120 s, a rerun that follows a
// failed concurrent run: both limits follow the CPU architecture like the unit pass limit (unit-timeout.sh).
test("the whole run gets 1200 s on Intel and 600 s on Apple silicon, and a file that times out alone 240 s and 120 s", (t) => {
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
    'run_with_timeout() { echo "limit: $1" >> "$LIMITS"; return 137; }',
    "check_script_tests",
  ].join("\n");
  for (const [arch, whole, limit] of [["x86_64", "1200", "240"], ["arm64", "600", "120"]]) {
    const limits = path.join(root, `limits-${arch}`);
    const env = { ...process.env, REPO_TOPLEVEL: root, PARENTODO_CPU_ARCH: arch, LIMITS: limits };
    delete env.NODE_TEST_CONTEXT;
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 30000, env });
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
  const env = { ...process.env, REPO_TOPLEVEL: root };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 30000, env });
  assert.equal(result.status, 0, result.stderr);
  const log = result.stdout.match(/combined run log: (\S+)\)/);
  assert.ok(log, result.stdout);
  t.after(() => fs.rmSync(log[1], { force: true }));
  assert.match(fs.readFileSync(log[1], "utf8"), /kept-in-the-log/);
});
