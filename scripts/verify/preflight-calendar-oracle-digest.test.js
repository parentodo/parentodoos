const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { runScriptTests, writeFile, gitRepo } = require("./preflight-doctor.fixture");

test("a calendar oracle fixture edit alone reruns the calendar oracle script test", (t) => {
  const root = gitRepo(t, "parentodo-digest-oracle-");
  const runs = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-digest-runs-")), "runs");
  t.after(() => fs.rmSync(path.dirname(runs), { recursive: true, force: true }));
  writeFile(
    root,
    "scripts/tools/calendar-oracle/calendar-oracle.test.js",
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n',
  );
  writeFile(root, "parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/goldens.json", "{}\n");
  const env = { RUNS_FILE: runs };
  const runCount = () => fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length;

  runScriptTests(root, env);
  assert.equal(runCount(), 1);
  runScriptTests(root, env);
  assert.equal(runCount(), 1, "an unchanged tree reran the script tests");

  writeFile(root, "parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/goldens.json", '{"G19":1}\n');
  runScriptTests(root, env);
  assert.equal(runCount(), 2, "a goldens.json edit did not rerun calendar-oracle.test.js");

  writeFile(root, "parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/sequences.json", "{}\n");
  runScriptTests(root, env);
  assert.equal(runCount(), 3, "a new fixture file did not rerun calendar-oracle.test.js");
});
