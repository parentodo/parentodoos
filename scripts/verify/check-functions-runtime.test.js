const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const checker = path.join(__dirname, "check-functions-runtime.js");

function makeRoot(t, pkg, firebase) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "functions-runtime-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  if (pkg !== undefined) {
    fs.mkdirSync(path.join(root, "functions"), { recursive: true });
    fs.writeFileSync(path.join(root, "functions", "package.json"), JSON.stringify(pkg));
  }
  if (firebase !== undefined) {
    fs.writeFileSync(path.join(root, "firebase.json"), JSON.stringify(firebase));
  }
  return root;
}

function run(root) {
  return spawnSync("node", [checker, root], { encoding: "utf8" });
}

test("accepts the deployed node 22 runtime", (t) => {
  const result = run(makeRoot(t, { engines: { node: "22" } }, { functions: { source: "functions" } }));
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /node22 matches the deployed runtime/);
});

test("accepts a matching nodejs22 override", (t) => {
  const result = run(makeRoot(t, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } }));
  assert.equal(result.status, 0, result.stderr);
});

test("refuses a decommissioned node 18 runtime", (t) => {
  const result = run(makeRoot(t, { engines: { node: "18" } }, {}));
  assert.equal(result.status, 1);
  assert.match(result.stderr, /ERROR: engines\.node=18 is not a runtime this repo deploys on/);
});

test("refuses a firebase.json runtime that conflicts with package.json", (t) => {
  const result = run(makeRoot(t, { engines: { node: "22" } }, { functions: { runtime: "nodejs18" } }));
  assert.equal(result.status, 1);
  assert.match(result.stderr, /ERROR: firebase\.json declares functions\.runtime=nodejs18 but functions\/package\.json runs node22/);
});

test("refuses a conflicting override inside a multi-codebase functions array", (t) => {
  const result = run(
    makeRoot(t, { engines: { node: "22" } }, { functions: [{ source: "functions" }, { source: "jobs", runtime: "nodejs20" }] }),
  );
  assert.equal(result.status, 1);
  assert.match(result.stderr, /functions\.runtime=nodejs20/);
});

test("warns instead of refusing when engines.node is absent", (t) => {
  const result = run(makeRoot(t, { name: "parentodo-functions" }, { functions: { source: "functions" } }));
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /declares no engines\.node/);
});

test("skips when there is no functions package", (t) => {
  const result = run(makeRoot(t, undefined, undefined));
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /skip: no functions\/package\.json/);
});
