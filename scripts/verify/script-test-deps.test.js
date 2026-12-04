"use strict";
// The acceptance contract of #162, run against real temp repos: a change selects only the tests whose entries cover it
// plus every "*" test; an uncovered change selects none; a stale list, a missing read, an untraceable path and a node
// change never select less; a partial gate run writes the executed list to the closure and no bare digest stamp; and
// --run --gate --base decides with the BASE commit's selector, so the working tree cannot relax it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const REPO = path.resolve(__dirname, "../..");
const CARRY = ["scripts/verify/script-test-deps.js", "scripts/verify/lib/script-test-deps.js", "scripts/verify/script-test-trace.js"];
const MANIFEST = "scripts/verify/script-test-deps.txt";
const CLOSURE = "parentodo-script-tests.closure";
const STAMP = "parentodo-script-tests.stamp";

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

function node(cwd, args, { env = {}, input } = {}) {
  const clean = { ...process.env };
  for (const name of ["MERGE_GATE", "NODE_OPTIONS", "NODE_TEST_CONTEXT", "PARENTODO_TRACE_DIR", "PARENTODO_TRACE_ROOT", "PARENTODO_TRACE_TEST", "PARENTODO_GATE_BASE", "SCRIPT_TESTS_TIMEOUT_MS"]) delete clean[name];
  return spawnSync(process.execPath, ["scripts/verify/script-test-deps.js", ...args], { cwd, env: { ...clean, ...env }, input, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}

const select = (cwd, changed, options = {}) => node(cwd, ["--select"], { input: changed.join("\0") + "\0", ...options });
const kinds = (result) => result.stdout.split("\n").filter(Boolean);

function writeTest(root, file, read) {
  const body = 'const fs = require("node:fs");\nconst test = require("node:test");\ntest("reads " + ' + JSON.stringify(read) + ', () => { fs.readFileSync(' + JSON.stringify(read) + ', "utf8"); });\n';
  fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
  fs.writeFileSync(path.join(root, file), body);
}

// A temp tree holding the tool and two tests that each read one fixture file, plus a test that starts a shell command
// (its reads cannot be traced, so it is always selected).
function fixture(t, { carry = true, blind = true, commit = false } = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "script-test-deps-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  if (carry) for (const rel of CARRY) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.copyFileSync(path.join(REPO, rel), path.join(root, rel));
  }
  fs.mkdirSync(path.join(root, "scripts/fixtures"), { recursive: true });
  fs.writeFileSync(path.join(root, "scripts/fixtures/a.txt"), "a\n");
  fs.writeFileSync(path.join(root, "scripts/fixtures/b.txt"), "b\n");
  fs.writeFileSync(path.join(root, "scripts/fixtures/other.txt"), "o\n");
  writeTest(root, "scripts/a.test.js", "scripts/fixtures/a.txt");
  writeTest(root, "scripts/b.test.js", "scripts/fixtures/b.txt");
  if (blind) {
    fs.mkdirSync(path.join(root, "scripts"), { recursive: true });
    fs.writeFileSync(path.join(root, "scripts/blind.test.js"), 'const { spawnSync } = require("node:child_process");\nconst test = require("node:test");\ntest("blind", () => { spawnSync("sh", ["-c", "true"]); });\n');
  }
  if (commit) {
    git(root, "init", "-q", "-b", "main");
    git(root, "config", "user.email", "t@example.test");
    git(root, "config", "user.name", "T");
  }
  return root;
}

function record(root, only = []) {
  const result = node(root, ["--record", ...only]);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  return result;
}

function commitAll(root, message) {
  git(root, "add", "-A");
  git(root, "commit", "-q", "-m", message);
  return git(root, "rev-parse", "HEAD");
}

const gitDir = (root) => path.join(root, ".git");
const closureOf = (root) => Object.fromEntries(fs.readFileSync(path.join(gitDir(root), CLOSURE), "utf8").split("\n").filter(Boolean).map((line) => [line.slice(0, line.indexOf("=")), line.slice(line.indexOf("=") + 1)]));

test("a change to one input runs the covering tests plus every * test, and says why", (t) => {
  const root = fixture(t);
  record(root);
  const plan = select(root, ["scripts/fixtures/a.txt"]);
  assert.equal(plan.status, 0, plan.stderr);
  assert.deepEqual(kinds(plan), ["some", "scripts/a.test.js", "scripts/blind.test.js"]);
  assert.match(plan.stderr, /2 of 3 test files selected .*a\.test\.js reads scripts\/fixtures\/a\.txt/);
});

test("a change no entry covers runs no test and states why", (t) => {
  const root = fixture(t, { blind: false });
  record(root);
  const plan = select(root, ["scripts/fixtures/other.txt"]);
  assert.equal(plan.status, 0, plan.stderr);
  assert.deepEqual(kinds(plan), ["none"]);
  assert.match(plan.stderr, /no script test reads a changed file \(1 changed\), 0 of 2 run/);
});

test("a selector harness file and a package file run the full set", (t) => {
  const root = fixture(t);
  record(root);
  for (const file of ["scripts/verify/script-test-deps.txt", "scripts/verify/script-test-trace.js", "scripts/package.json", "scripts/lib/package.json"]) {
    const plan = select(root, [file]);
    assert.deepEqual(kinds(plan), ["full"], file);
    assert.match(plan.stderr, /full set \(3\)/, file);
  }
});

test("a node child started without an env is traced, so its reads are recorded", (t) => {
  const root = fixture(t);
  fs.writeFileSync(path.join(root, "scripts/child-one.js"), 'require("node:fs").readFileSync("scripts/fixtures/child-one.txt", "utf8");\n');
  fs.writeFileSync(path.join(root, "scripts/child-two.js"), 'require("node:fs").readFileSync("scripts/fixtures/child-two.txt", "utf8");\n');
  fs.writeFileSync(path.join(root, "scripts/fixtures/child-one.txt"), "one\n");
  fs.writeFileSync(path.join(root, "scripts/fixtures/child-two.txt"), "two\n");
  fs.writeFileSync(path.join(root, "scripts/child-reader.test.js"),
    'const { spawnSync } = require("node:child_process");\n'
    + 'const test = require("node:test");\n'
    + 'test("children", () => {\n'
    + '  for (const [script, options] of [["scripts/child-one.js", { encoding: "utf8" }], ["scripts/child-two.js", undefined]]) {\n'
    + '    const run = options === undefined ? spawnSync(process.execPath, [script]) : spawnSync(process.execPath, [script], options);\n'
    + '    if (run.status !== 0) throw new Error(String(run.stderr));\n'
    + '  }\n'
    + '});\n');
  record(root);
  const entry = fs.readFileSync(path.join(root, MANIFEST), "utf8").split("\n")
    .filter((line) => line.startsWith("scripts/child-reader.test.js\t")).map((line) => line.split("\t")[1]);
  for (const read of ["scripts/fixtures/child-one.txt", "scripts/fixtures/child-two.txt"]) {
    assert.ok(entry.includes(read) || entry.includes("*"), read + " must be recorded, or the test must be *; entry: " + entry.join(", "));
  }
});

test("a node major.minor change runs the full set but does not fail --check on its own", (t) => {
  const root = fixture(t);
  record(root);
  const text = fs.readFileSync(path.join(root, MANIFEST), "utf8").replace(/node=\S+/, "node=0.0");
  fs.writeFileSync(path.join(root, MANIFEST), text);
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/a.txt"])), ["full"]);
  const check = node(root, ["--check"]);
  assert.equal(check.status, 0, check.stderr);
});

test("--current fails a stale list and its Fix line names --record", (t) => {
  const root = fixture(t);
  record(root);
  const file = path.join(root, MANIFEST);
  fs.writeFileSync(file, fs.readFileSync(file, "utf8").split("\n").filter((line) => !line.startsWith("scripts/b.test.js\t")).join("\n"));
  const current = node(root, ["--current"]);
  assert.equal(current.status, 1);
  assert.match(current.stderr, /1 test file\(s\) have no entry in scripts\/verify\/script-test-deps\.txt \(scripts\/b\.test\.js\)/);
  assert.match(current.stderr, /Fix: node scripts\/verify\/script-test-deps\.js --record/);
});

test("--check fails a test that reads a path its entry lacks, and one whose entry does not match a regeneration", (t) => {
  const root = fixture(t);
  record(root);
  const file = path.join(root, MANIFEST);
  const text = fs.readFileSync(file, "utf8");
  fs.writeFileSync(file, text.replace(/^scripts\/a\.test\.js\tscripts\/fixtures\/a\.txt\n/m, ""));
  const missing = node(root, ["--run", "scripts/a.test.js"]);
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /a\.test\.js reads 1 path\(s\) that scripts\/verify\/script-test-deps\.txt does not list for it \(scripts\/fixtures\/a\.txt\)/);

  fs.writeFileSync(file, text + "scripts/a.test.js\tscripts/fixtures/never.txt\n");
  const extra = node(root, ["--check"]);
  assert.equal(extra.status, 1);
  assert.match(extra.stderr, /a\.test\.js lists 1 path\(s\) it no longer reads \(scripts\/fixtures\/never\.txt\)/);
});

test("--run --gate --base on a base without the selector runs the full set and writes a full closure, no stamp", (t) => {
  const root = fixture(t, { carry: false, commit: true });
  const base = commitAll(root, "base without the tool");
  for (const rel of CARRY) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.copyFileSync(path.join(REPO, rel), path.join(root, rel));
  }
  record(root);
  commitAll(root, "add the tool");
  fs.writeFileSync(path.join(root, "scripts/fixtures/a.txt"), "changed\n");
  const run = node(root, ["--run", "--gate", "--base", base], { env: { MERGE_GATE: "true" } });
  assert.equal(run.status, 0, run.stdout + run.stderr);
  assert.match(run.stderr, /the base \w+ has no scripts\/verify\/script-test-deps\.js/);
  const closure = closureOf(root);
  assert.equal(closure.mode, "full");
  assert.equal(closure.base, base);
  assert.equal(closure.executed, "scripts/a.test.js scripts/b.test.js scripts/blind.test.js");
  assert.equal(fs.existsSync(path.join(gitDir(root), STAMP)), false, "a gate run must not write the bare stamp");
});

test("--run --gate --base selects with the base selector and writes a partial closure", (t) => {
  const root = fixture(t, { commit: true });
  record(root);
  const base = commitAll(root, "base");
  fs.writeFileSync(path.join(root, "scripts/fixtures/a.txt"), "changed\n");
  commitAll(root, "change a");
  const run = node(root, ["--run", "--gate", "--base", base], { env: { MERGE_GATE: "true" } });
  assert.equal(run.status, 0, run.stdout + run.stderr);
  const closure = closureOf(root);
  assert.equal(closure.mode, "partial");
  assert.equal(closure.base, base);
  assert.equal(closure.executed, "scripts/a.test.js scripts/blind.test.js");
  assert.equal(fs.existsSync(path.join(gitDir(root), STAMP)), false);
});

test("--run --gate --base decides with the base selector, so a working-tree list cannot hide a read", (t) => {
  const root = fixture(t, { commit: true });
  record(root);
  const base = commitAll(root, "base");
  fs.writeFileSync(path.join(root, "scripts/fixtures/a.txt"), "changed\n");
  commitAll(root, "change a");
  // A lane that drops the read from the working-tree list would select only the * test. The base list still selects a.
  const file = path.join(root, MANIFEST);
  fs.writeFileSync(file, fs.readFileSync(file, "utf8").replace(/^scripts\/a\.test\.js\tscripts\/fixtures\/a\.txt\n/m, ""));
  const run = node(root, ["--run", "--gate", "--base", base], { env: { MERGE_GATE: "true" } });
  assert.equal(run.status, 1, run.stdout + run.stderr);
  assert.match(run.stderr, /a\.test\.js reads 1 path\(s\) that scripts\/verify\/script-test-deps\.txt does not list for it \(scripts\/fixtures\/a\.txt\)/);
});

test("--run --gate refuses a listing that has no entry for a test or names a gone test", (t) => {
  const root = fixture(t, { commit: true });
  record(root);
  const base = commitAll(root, "base");
  const file = path.join(root, MANIFEST);
  const text = fs.readFileSync(file, "utf8");
  fs.writeFileSync(file, text.split("\n").filter((line) => !line.startsWith("scripts/b.test.js\t")).join("\n"));
  const missing = node(root, ["--run", "--gate", "--base", base], { env: { MERGE_GATE: "true" } });
  assert.equal(missing.status, 1, missing.stdout + missing.stderr);
  assert.match(missing.stderr, /1 test file\(s\) have no entry in scripts\/verify\/script-test-deps\.txt \(scripts\/b\.test\.js\)/);
  assert.match(missing.stderr, /Fix: node scripts\/verify\/script-test-deps\.js --record/);

  fs.writeFileSync(file, text + "scripts/gone.test.js\tscripts/fixtures/a.txt\n");
  const gone = node(root, ["--run", "--gate", "--base", base], { env: { MERGE_GATE: "true" } });
  assert.equal(gone.status, 1, gone.stdout + gone.stderr);
  assert.match(gone.stderr, /names 1 test file\(s\) that no longer exist \(scripts\/gone\.test\.js\)/);
  assert.match(gone.stderr, /Fix: node scripts\/verify\/script-test-deps\.js --record/);
});

test("a closure does not skip an amended range whose file content changed at the same path", (t) => {
  const root = fixture(t, { commit: true });
  record(root);
  const base = commitAll(root, "base");
  fs.writeFileSync(path.join(root, "scripts/fixtures/a.txt"), "first\n");
  fs.writeFileSync(path.join(root, "scripts/a.test.js"),
    'const assert = require("node:assert/strict");\nconst fs = require("node:fs");\nconst test = require("node:test");\ntest("reads a", () => { assert.equal(fs.readFileSync("scripts/fixtures/a.txt", "utf8"), "first\\n"); });\n');
  commitAll(root, "change a");
  const first = node(root, ["--run", "--gate", "--base", base]);
  assert.equal(first.status, 0, first.stdout + first.stderr);
  fs.writeFileSync(path.join(root, "scripts/fixtures/a.txt"), "second\n");
  git(root, "add", "scripts/fixtures/a.txt");
  git(root, "commit", "-q", "--amend", "--no-edit");
  const second = node(root, ["--run", "--gate", "--base", base]);
  assert.equal(second.status, 1, second.stdout + second.stderr);
});

test("a traced run that overruns its timeout fails with a clear line", (t) => {
  const root = fixture(t, { blind: false });
  fs.writeFileSync(path.join(root, "scripts/slow.test.js"), "setTimeout(() => {}, 15000);\n");
  fs.writeFileSync(path.join(root, MANIFEST), "scripts/slow.test.js\tscripts/slow.test.js\n");
  const run = node(root, ["--run", "scripts/slow.test.js"], { env: { SCRIPT_TESTS_TIMEOUT_MS: "1000" } });
  assert.equal(run.status, 1, run.stdout + run.stderr);
  assert.match(run.stderr, /SCRIPT_TESTS:TESTS_FAILED: the traced run hit its 1 s limit/);
});

test("a symlink or a gitlink in the range runs the full set", (t) => {
  for (const kind of ["symlink", "gitlink"]) {
    const root = fixture(t, { commit: true });
    record(root);
    const base = commitAll(root, "base");
    if (kind === "symlink") {
      fs.symlinkSync("a.txt", path.join(root, "scripts/fixtures/link"));
      git(root, "add", "scripts/fixtures/link");
    } else {
      git(root, "update-index", "--add", "--cacheinfo", "160000," + "1".repeat(40) + ",scripts/vendor");
    }
    git(root, "commit", "-q", "-m", kind);
    const run = node(root, ["--run", "--gate", "--base", base], { env: { MERGE_GATE: "true" } });
    assert.equal(run.status, 0, kind + "\n" + run.stdout + run.stderr);
    assert.match(run.stderr, /is a symlink, a gitlink or a type change in the range/, kind);
    assert.equal(closureOf(root).mode, "full", kind);
  }
});

test("--run --gate --every runs every test and writes a full closure", (t) => {
  const root = fixture(t, { commit: true });
  record(root);
  commitAll(root, "base");
  const run = node(root, ["--run", "--gate", "--every"], { env: { MERGE_GATE: "true" } });
  assert.equal(run.status, 0, run.stdout + run.stderr);
  const closure = closureOf(root);
  assert.equal(closure.mode, "full");
  assert.equal(closure.executed, "scripts/a.test.js scripts/b.test.js scripts/blind.test.js");
  assert.equal(fs.existsSync(path.join(gitDir(root), STAMP)), false);
});
