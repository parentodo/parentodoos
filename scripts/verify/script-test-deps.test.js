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
const CARRY = ["scripts/verify/script-test-deps.js", "scripts/verify/lib/script-test-deps.js", "scripts/verify/lib/run-with-limit.js", "scripts/verify/script-test-trace.js"];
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

const manifestEntry = (root, test) => fs.readFileSync(path.join(root, MANIFEST), "utf8").split("\n").filter((line) => line.startsWith(test + "\t")).map((line) => line.split("\t")[1]);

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
  assert.match(plan.stderr, /selected=2 unselectable=1 skipped=1/);
});

test("a change no entry covers runs no test and states why", (t) => {
  const root = fixture(t, { blind: false });
  record(root);
  const plan = select(root, ["scripts/fixtures/other.txt"]);
  assert.equal(plan.status, 0, plan.stderr);
  assert.deepEqual(kinds(plan), ["none"]);
  assert.match(plan.stderr, /no script test reads a changed file \(1 changed\), 0 of 2 run/);
  assert.match(plan.stderr, /selected=0 unselectable=0 skipped=2/);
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

const SPAWN = 'const { spawnSync } = require("node:child_process");\nconst test = require("node:test");\n';

function outsideDir(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "script-test-outside-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test("a command that runs outside the repo and names no repo path leaves its test selectable", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  fs.writeFileSync(path.join(root, "scripts/contained.test.js"),
    SPAWN + 'test("contained", () => { spawnSync("sh", ["-c", "true"], { cwd: ' + JSON.stringify(outside) + ' }); });\n');
  record(root);
  const entry = manifestEntry(root, "scripts/contained.test.js");
  assert.ok(!entry.includes("*"), "a contained command leaves no *: " + entry.join(", "));
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/other.txt"])), ["none"]);
});

test("a command that names a repo path stays always selected, and the counts say so", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const read = path.join(root, "scripts/fixtures/a.txt");
  fs.writeFileSync(path.join(root, "scripts/names.test.js"),
    SPAWN + 'test("names", () => { spawnSync("sh", ["-c", ' + JSON.stringify("cat " + JSON.stringify(read)) + '], { cwd: ' + JSON.stringify(outside) + ' }); });\n');
  record(root);
  assert.ok(manifestEntry(root, "scripts/names.test.js").includes("*"), "a repo path in the command keeps the *");
  const plan = select(root, ["scripts/fixtures/other.txt"]);
  assert.deepEqual(kinds(plan), ["some", "scripts/names.test.js"]);
  assert.match(plan.stderr, /selected=1 unselectable=1 skipped=2/);
});

test("a script outside the repo that reads a repo path keeps its test always selected", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const script = path.join(outside, "read-repo.sh");
  fs.writeFileSync(script, "cat " + JSON.stringify(path.join(root, "scripts/fixtures/a.txt")) + "\n");
  fs.writeFileSync(path.join(root, "scripts/script.test.js"),
    SPAWN + 'test("script", () => { spawnSync("bash", [' + JSON.stringify(script) + '], { cwd: ' + JSON.stringify(outside) + ' }); });\n');
  record(root);
  assert.ok(manifestEntry(root, "scripts/script.test.js").includes("*"), "a script that names the repo keeps the *");
});

test("a command whose environment names the repo keeps its test always selected", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const script = 'cat "$REPO/scripts/fixtures/a.txt"';
  fs.writeFileSync(path.join(root, "scripts/env.test.js"),
    SPAWN + 'test("env", () => { spawnSync("sh", ["-c", ' + JSON.stringify(script) + '], { cwd: ' + JSON.stringify(outside) + ', env: { ...process.env, REPO: ' + JSON.stringify(root) + ' } }); });\n');
  record(root);
  assert.ok(manifestEntry(root, "scripts/env.test.js").includes("*"), "an environment that names the repo keeps the *");
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/other.txt"])), ["some", "scripts/env.test.js"]);
});

test("a wrapper run as the command that names the repo keeps its test always selected", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const wrapper = path.join(outside, "run-repo.sh");
  fs.writeFileSync(wrapper, "#!/bin/sh\ncat " + JSON.stringify(path.join(root, "scripts/fixtures/a.txt")) + "\n", { mode: 0o755 });
  fs.writeFileSync(path.join(root, "scripts/wrapper.test.js"),
    SPAWN + 'test("wrapper", () => { spawnSync(' + JSON.stringify(wrapper) + ', [], { cwd: ' + JSON.stringify(outside) + ' }); });\n');
  record(root);
  assert.ok(manifestEntry(root, "scripts/wrapper.test.js").includes("*"), "a wrapper that names the repo keeps the *");
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/other.txt"])), ["some", "scripts/wrapper.test.js"]);
});

test("a test's explicit child environment is handed over unchanged", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  fs.writeFileSync(path.join(root, "scripts/env-kept.test.js"),
    SPAWN + 'test("env kept", () => { const run = spawnSync("/usr/bin/env", [], { cwd: ' + JSON.stringify(outside) + ', env: { PATH: process.env.PATH, CLAUDE_PROJECT_DIR: "/kept" } }); if (!String(run.stdout).includes("CLAUDE_PROJECT_DIR=/kept")) throw new Error("child saw " + run.stdout); });\n');
  record(root);
  assert.ok(!manifestEntry(root, "scripts/env-kept.test.js").includes("*"), "the child is contained and its env is its own");
});

test("a declared input makes a test selectable, and a change under it selects the test", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const read = path.join(root, "scripts/fixtures/a.txt");
  fs.writeFileSync(path.join(root, "scripts/declared.test.js"),
    "// script-test-inputs: scripts/fixtures/\n" + SPAWN + 'test("declared", () => { spawnSync("sh", ["-c", ' + JSON.stringify("cat " + JSON.stringify(read)) + '], { cwd: ' + JSON.stringify(outside) + ' }); });\n');
  record(root);
  const entry = manifestEntry(root, "scripts/declared.test.js");
  assert.ok(entry.includes("scripts/fixtures/"), entry.join(", "));
  assert.ok(!entry.includes("*"), "a covered declaration leaves no *: " + entry.join(", "));
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/other.txt"])), ["some", "scripts/declared.test.js"]);
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/a.txt"])), ["some", "scripts/a.test.js", "scripts/declared.test.js"]);
});

test("a declaration cannot clear the always-selected mark for a command that runs inside the repo", (t) => {
  const root = fixture(t, { blind: false });
  fs.writeFileSync(path.join(root, "scripts/inside.test.js"),
    "// script-test-inputs: scripts/fixtures/\n" + SPAWN + 'test("inside", () => { spawnSync("sh", ["-c", "true"]); });\n');
  const recorded = node(root, ["--record"]);
  assert.equal(recorded.status, 1, recorded.stdout + recorded.stderr);
  assert.match(recorded.stderr, /DEPS_DECLARATION: scripts\/inside\.test\.js .* runs inside the repo .* cannot narrow it/);
  assert.ok(manifestEntry(root, "scripts/inside.test.js").includes("*"), "a repo-cwd command stays always selected");
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/other.txt"])), ["some", "scripts/inside.test.js"]);
});

test("a test that starts an untraceable command with no declaration stays always selected", (t) => {
  const root = fixture(t);
  record(root);
  assert.ok(manifestEntry(root, "scripts/blind.test.js").includes("*"));
  assert.deepEqual(kinds(select(root, ["scripts/fixtures/other.txt"])), ["some", "scripts/blind.test.js"]);
});

test("a declaration that misses a path its command names keeps the test always selected and fails the check", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const read = path.join(root, "scripts/fixtures/a.txt");
  fs.writeFileSync(path.join(root, "scripts/half.test.js"),
    "// script-test-inputs: scripts/a.test.js\n" + SPAWN + 'test("half", () => { spawnSync("sh", ["-c", ' + JSON.stringify("cat " + JSON.stringify(read)) + '], { cwd: ' + JSON.stringify(outside) + ' }); });\n');
  const recorded = node(root, ["--record"]);
  assert.equal(recorded.status, 1, recorded.stdout + recorded.stderr);
  assert.match(recorded.stderr, /DEPS_DECLARATION: scripts\/half\.test\.js starts a command .* names scripts\/fixtures\/a\.txt/);
  assert.ok(manifestEntry(root, "scripts/half.test.js").includes("*"));
  const check = node(root, ["--check"]);
  assert.equal(check.status, 1, check.stdout + check.stderr);
  assert.match(check.stderr, /DEPS_DECLARATION: scripts\/half\.test\.js/);
});

test("a declaration outside the repo or naming nothing fails the record and stays always selected", (t) => {
  const root = fixture(t, { blind: false });
  const bad = { "scripts/bad-dots.test.js": "../outside", "scripts/bad-gone.test.js": "scripts/fixtures/gone.txt" };
  for (const [file, word] of Object.entries(bad)) {
    fs.writeFileSync(path.join(root, file),
      "// script-test-inputs: " + word + "\n" + SPAWN + 'test("bad", () => { spawnSync("sh", ["-c", "true"]); });\n');
  }
  const recorded = node(root, ["--record"]);
  assert.equal(recorded.status, 1, recorded.stdout + recorded.stderr);
  assert.match(recorded.stderr, /scripts\/bad-dots\.test\.js declares an input that cannot be used \(\.\.\/outside is not a repo path/);
  assert.match(recorded.stderr, /scripts\/bad-gone\.test\.js declares an input that cannot be used \(scripts\/fixtures\/gone\.txt names no file/);
  for (const file of Object.keys(bad)) assert.ok(manifestEntry(root, file).includes("*"), file);
  const check = node(root, ["--check"]);
  assert.equal(check.status, 1, check.stdout + check.stderr);
  assert.match(check.stderr, /DEPS_DECLARATION: scripts\/bad-dots\.test\.js/);
});

test("a read made only inside a worker thread is recorded, with or without an execArgv of its own", (t) => {
  const root = fixture(t, { blind: false });
  for (const name of ["one", "two"]) {
    fs.writeFileSync(path.join(root, "scripts/worker-" + name + ".js"), 'require("node:fs").readFileSync("scripts/fixtures/worker-' + name + '.txt", "utf8");\n');
    fs.writeFileSync(path.join(root, "scripts/fixtures/worker-" + name + ".txt"), name + "\n");
  }
  fs.writeFileSync(path.join(root, "scripts/worker.test.js"),
    'const { Worker } = require("node:worker_threads");\n'
    + 'const path = require("node:path");\n'
    + 'const test = require("node:test");\n'
    + 'test("workers", async () => {\n'
    + '  for (const [script, options] of [["scripts/worker-one.js", undefined], ["scripts/worker-two.js", { execArgv: [] }]]) {\n'
    + '    const worker = new Worker(path.resolve(script), options);\n'
    + '    const code = await new Promise((resolve, reject) => { worker.on("error", reject); worker.on("exit", resolve); });\n'
    + '    if (code !== 0) throw new Error(script + " exit " + code);\n'
    + '  }\n'
    + '});\n');
  record(root);
  const entry = manifestEntry(root, "scripts/worker.test.js");
  for (const read of ["scripts/fixtures/worker-one.txt", "scripts/fixtures/worker-two.txt"]) assert.ok(entry.includes(read), read + " must be recorded; entry: " + entry.join(", "));
});

test("a node child that names its own trace folder is *, so a test cannot hide a read behind it", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  fs.writeFileSync(path.join(root, "scripts/hidden-read.js"), 'require("node:fs").readFileSync("scripts/fixtures/hidden.txt", "utf8");\n');
  fs.writeFileSync(path.join(root, "scripts/fixtures/hidden.txt"), "h\n");
  fs.writeFileSync(path.join(root, "scripts/own-dir.test.js"),
    SPAWN + 'test("own trace dir", () => { const run = spawnSync(process.execPath, ["scripts/hidden-read.js"], { env: { ...process.env, PARENTODO_TRACE_DIR: ' + JSON.stringify(outside) + ' } }); if (run.status !== 0) throw new Error(String(run.stderr)); });\n');
  record(root);
  const entry = manifestEntry(root, "scripts/own-dir.test.js");
  assert.ok(entry.includes("scripts/fixtures/hidden.txt") || entry.includes("*"), "the child's read must be recorded, or the test must be *; entry: " + entry.join(", "));
});

test("a traced run whose runner ignores SIGTERM is still stopped at its limit", (t) => {
  const root = fixture(t, { blind: false });
  const outside = outsideDir(t);
  const deaf = path.join(outside, "deaf-runner.js");
  fs.writeFileSync(deaf, 'if (process.execArgv.includes("--test")) process.on("SIGTERM", () => { const end = Date.now() + 120000; while (Date.now() < end); });\n'); // bound-ok: a runner deaf to SIGTERM drives the timeout path
  fs.writeFileSync(path.join(root, "scripts/slow.test.js"),
    'const parent = process.ppid;\nsetInterval(() => { try { process.kill(parent, 0); } catch { process.exit(0); } }, 100);\nsetTimeout(() => process.exit(0), 60000);\n');
  fs.writeFileSync(path.join(root, MANIFEST), "scripts/slow.test.js\tscripts/slow.test.js\n");
  const started = Date.now();
  const run = node(root, ["--run", "scripts/slow.test.js"], { env: { SCRIPT_TESTS_TIMEOUT_MS: "1000", NODE_OPTIONS: "--require " + JSON.stringify(deaf) } });
  const seconds = (Date.now() - started) / 1000;
  assert.equal(run.status, 1, run.stdout + run.stderr);
  assert.ok(seconds < 90, "the runner ignored SIGTERM and the run took " + seconds + " s, so the limit never escalated");
});

test("--record writes nothing when a test fails", (t) => {
  const root = fixture(t, { blind: false });
  fs.writeFileSync(path.join(root, "scripts/fails.test.js"), 'const test = require("node:test");\ntest("fails", () => { throw new Error("boom"); });\n');
  const recorded = node(root, ["--record"]);
  assert.equal(recorded.status, 1, recorded.stdout + recorded.stderr);
  assert.equal(fs.existsSync(path.join(root, MANIFEST)), false, "a failed run wrote the list: " + recorded.stderr);
  assert.match(recorded.stderr, /SCRIPT_TESTS:DEPS_RECORD: .*fail.*nothing was written/);
});
