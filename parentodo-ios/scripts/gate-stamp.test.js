const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const helper = path.join(__dirname, "gate-stamp.sh");
const APPENDER = "printf 'run\\n' >> \"$GATE_LOG\"";

function makeFixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-stamp-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const sources = path.join(root, "Sources");
  const derived = path.join(root, "DerivedFileDir");
  fs.mkdirSync(sources, { recursive: true });
  fs.mkdirSync(derived, { recursive: true });
  fs.writeFileSync(path.join(sources, "A.swift"), "struct A {}\n");
  const config = path.join(root, "config.yml");
  fs.writeFileSync(config, "rules: 1\n");
  return { root, sources, config, derived, log: path.join(root, "runs.log") };
}

function invoke(fixture, args) {
  return spawnSync("bash", [helper, ...args], {
    env: { ...process.env, DERIVED_FILE_DIR: fixture.derived, GATE_LOG: fixture.log },
    encoding: "utf8",
  });
}

function gate(fixture, command = APPENDER) {
  return invoke(fixture, ["run", "sample", fixture.sources, fixture.config, "--", "bash", "-c", command]);
}

function runs(fixture) {
  if (!fs.existsSync(fixture.log)) return 0;
  return fs.readFileSync(fixture.log, "utf8").trim().split("\n").filter(Boolean).length;
}

test("runs the gate on a fresh DerivedData and skips it on the next build", (t) => {
  const fixture = makeFixture(t);
  const first = gate(fixture);
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.match(first.stdout, /note: \[gate\] sample: running/);
  assert.equal(runs(fixture), 1);

  const second = gate(fixture);
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.match(second.stdout, /note: \[gate\] sample: inputs unchanged, skipped/);
  assert.equal(runs(fixture), 1, "an unchanged build must not run the gate body");
});

test("re-runs when a file inside a directory input changes", (t) => {
  const fixture = makeFixture(t);
  gate(fixture);
  fs.writeFileSync(path.join(fixture.sources, "A.swift"), "struct A { let x = 1 }\n");
  const result = gate(fixture);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(runs(fixture), 2);
});

test("re-runs when a file is added to a directory input", (t) => {
  const fixture = makeFixture(t);
  gate(fixture);
  fs.writeFileSync(path.join(fixture.sources, "B.swift"), "struct B {}\n");
  gate(fixture);
  assert.equal(runs(fixture), 2);
});

test("re-runs when a file is removed from a directory input", (t) => {
  const fixture = makeFixture(t);
  gate(fixture);
  fs.rmSync(path.join(fixture.sources, "A.swift"));
  gate(fixture);
  assert.equal(runs(fixture), 2);
});

test("re-runs when a plain file input changes", (t) => {
  const fixture = makeFixture(t);
  gate(fixture);
  fs.writeFileSync(fixture.config, "rules: 2\n");
  gate(fixture);
  assert.equal(runs(fixture), 2);
});

test("re-runs when the gate command changes", (t) => {
  const fixture = makeFixture(t);
  gate(fixture);
  const changed = gate(fixture, "true");
  assert.equal(changed.status, 0, changed.stdout + changed.stderr);
  assert.match(changed.stdout, /note: \[gate\] sample: running/, "a changed gate command must re-run");
});

test("does not record a failing gate, so the next build runs it again", (t) => {
  const fixture = makeFixture(t);
  const failed = gate(fixture, "exit 3");
  assert.equal(failed.status, 3, "the gate exit status must propagate");

  const green = gate(fixture);
  assert.equal(green.status, 0, green.stdout + green.stderr);
  assert.match(green.stdout, /note: \[gate\] sample: running/, "a failed run must not leave a stamp");
  assert.equal(runs(fixture), 1);
});

test("fails loudly when a listed input is missing", (t) => {
  const fixture = makeFixture(t);
  const result = invoke(fixture, [
    "run",
    "sample",
    path.join(fixture.root, "absent"),
    "--",
    "bash",
    "-c",
    APPENDER,
  ]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /missing input/);
  assert.equal(runs(fixture), 0, "the gate body must not run against an unknown input set");
});

test("rejects a malformed invocation", (t) => {
  const fixture = makeFixture(t);
  assert.equal(invoke(fixture, []).status, 2);
  assert.equal(invoke(fixture, ["check", "sample", fixture.sources]).status, 2);
  assert.equal(invoke(fixture, ["run", "sample", fixture.sources]).status, 2);
  assert.equal(invoke(fixture, ["run", "bad name", fixture.sources, "--", "true"]).status, 2);
});
