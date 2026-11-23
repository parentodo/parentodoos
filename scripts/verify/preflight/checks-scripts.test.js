const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const checksScriptsPath = path.join(__dirname, "checks-scripts.sh");

// The imac refused git-hooks.test.js and build-slot.test.js at 120 s while each passed in under 60 s on the M4: the
// per-file limit follows the CPU architecture like the unit pass limit (unit-timeout.sh).
test("a file that times out alone is refused at 240 s on Intel and 120 s on Apple silicon", (t) => {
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
  for (const [arch, limit] of [["x86_64", "240"], ["arm64", "120"]]) {
    const limits = path.join(root, `limits-${arch}`);
    const env = { ...process.env, REPO_TOPLEVEL: root, PARENTODO_CPU_ARCH: arch, LIMITS: limits };
    delete env.NODE_TEST_CONTEXT;
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 30000, env });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(limits, "utf8"), `limit: 600\nlimit: ${limit}\n`, arch);
    assert.match(result.stdout, new RegExp(`record: script_tests refuse false false script tests failed: scripts/slow\\.test\\.js \\(timeout ${limit}s\\) manual`), arch);
  }
});
