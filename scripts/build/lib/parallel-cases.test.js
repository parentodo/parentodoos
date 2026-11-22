const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// Runs a generated test file in its own node process and returns how node:test judged it.
function runCases(t, body, { callRun = true } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parallel-cases-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "cases.test.js");
  fs.writeFileSync(file, `const nodeTest = require("node:test");
const { parallelCases } = require(${JSON.stringify(path.join(__dirname, "parallel-cases.js"))});
const { test, run } = parallelCases(nodeTest, "suite", 4);
${body}
${callRun ? "run();" : ""}
`);
  // NODE_TEST_CONTEXT makes a nested node --test skip its files, so the child must not inherit it.
  const { NODE_TEST_CONTEXT, ...env } = process.env;
  const run = spawnSync(process.execPath, ["--test", file], { encoding: "utf8", env });
  return { status: run.status, output: run.stdout + run.stderr };
}

test("a case in the (name, options, fn) form whose body throws is reported as failing", (t) => {
  const run = runCases(t, 'test("throws with options", { timeout: 5000 }, async () => { throw new Error("body ran"); });');
  assert.notEqual(run.status, 0, run.output);
  assert.match(run.output, /body ran/);
});

test("a case in the (name, fn) form whose body throws is reported as failing", (t) => {
  const run = runCases(t, 'test("throws", () => { throw new Error("body ran"); });');
  assert.notEqual(run.status, 0, run.output);
  assert.match(run.output, /body ran/);
});

test("passing cases in both forms run their bodies and pass", (t) => {
  const run = runCases(t, 'test("a", () => {}); test("b", { timeout: 5000 }, async () => {});');
  assert.equal(run.status, 0, run.output);
  assert.match(run.output, /pass 2/);
});

test("a file that registers cases and never calls run() fails and names the fix", (t) => {
  const run = runCases(t, 'test("never handed", () => {}); nodeTest("a direct case", () => {});', { callRun: false });
  assert.notEqual(run.status, 0, run.output);
  assert.match(run.output, /1 registered case\(s\) never ran, first "never handed"\. Fix: call run\(\) once, after the last test\(\)/);
});

test("a case registered after run() fails instead of being dropped", (t) => {
  const run = runCases(t, 'run(); test("late", () => {});', { callRun: false });
  assert.notEqual(run.status, 0, run.output);
  assert.match(run.output, /never ran, first "late"/);
});
