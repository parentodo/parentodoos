const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const root = path.join(__dirname, "..", "..");
const CHECK = "scripts/verify/checks.d/13-doc-source-paths.sh";
const SCRIPT = "scripts/verify/check-doc-source-paths.sh";
const RUNNER = "scripts/verify/run-checks.sh";
const SOURCE = "parentodo-ios/Parentodo/Sources/Models/Foo.swift";
const ALL_CLEAR = /All documented source paths exist/;
const baseEnv = { ...process.env };
for (const name of ["PARENTODO_CHECK_ROOT", "GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete baseEnv[name];

// A git repo that holds check 13, its script, one document and the source file the document names.
function sandbox(t, more = {}) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-doc-source-paths-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const files = { "docs/Foo.md": "# Foo\n\nSource: `" + SOURCE + "`\n", [SOURCE]: "struct Foo {}\n", ...more };
  for (const [file, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
  }
  for (const file of [CHECK, SCRIPT, RUNNER, "scripts/verify/lib/run-check.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/checks.d/README"]) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(root, file), path.join(repo, file));
  }
  for (const args of [["init", "-q", "-b", "lane"], ["add", "-A"]]) assert.equal(spawnSync("git", args, { cwd: repo, encoding: "utf8" }).status, 0, args.join(" "));
  const bash = (file, args, env) => spawnSync("bash", [path.join(repo, file), ...args], { cwd: repo, encoding: "utf8", env: { ...baseEnv, ...env } });
  return { repo, check: (env = {}) => bash(CHECK, ["--all"], env), script: (env = {}) => bash(SCRIPT, [], env), runChecks: (env = {}) => bash(RUNNER, ["--all"], env) };
}

function assertFinding(result, label) {
  assert.equal(result.status, 1, label + ": " + result.stdout + result.stderr);
  assert.match(result.stdout, /^DOC-PATH: .* at scripts\/verify\/check-doc-source-paths\.sh:\d+\. Fix: /m, label);
  assert.doesNotMatch(result.stdout + result.stderr, ALL_CLEAR, label);
}

test("the sandbox passes while git and the document can be read", (t) => {
  const { check, script } = sandbox(t);
  assert.equal(check().status, 0);
  const direct = script();
  assert.equal(direct.status, 0, direct.stdout + direct.stderr);
  assert.match(direct.stdout, ALL_CLEAR);
});

test("check 13 --all fails with a finding when git cannot list the documents", (t) => {
  const { repo, check, script } = sandbox(t);
  fs.writeFileSync(path.join(repo, "garbage-index"), "not an index\n");
  for (const [label, env] of [["no git folder", { GIT_DIR: "/nonexistent" }], ["an unreadable index", { GIT_INDEX_FILE: path.join(repo, "garbage-index") }]]) {
    assertFinding(check(env), label);
    const direct = script(env);
    assert.equal(direct.status, 1, label + ": " + direct.stdout + direct.stderr);
    assert.doesNotMatch(direct.stdout + direct.stderr, ALL_CLEAR, label);
  }
});

test("check 13 --all fails with a finding that names a tracked document it cannot read", (t) => {
  const { repo, check } = sandbox(t);
  fs.chmodSync(path.join(repo, "docs/Foo.md"), 0o000);
  const result = check();
  assertFinding(result, "a document with no read permission");
  assert.match(result.stdout, /^DOC-PATH: .*docs\/Foo\.md/m);
});

test("a dangling path is still one finding per path, with no scan finding beside it", (t) => {
  const { repo, check } = sandbox(t);
  fs.rmSync(path.join(repo, SOURCE));
  const result = check();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.equal(result.stdout, "DOC-PATH: the document names a source file that does not exist (" + SOURCE + ") at docs/Foo.md:1. Fix: search the document for that path, then write the new path of the file or delete the reference.\n");
});

// git ls-files prints a name with a byte over 127 inside quotes with octal escapes, and no such file is on disk.
test("a document whose name is not ASCII is judged like any other", (t) => {
  const missing = "parentodo-ios/Parentodo/Sources/Models/Gone.swift";
  const { check } = sandbox(t, { "docs/제안서.md": "See `" + missing + "`.\n" });
  const result = check();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.equal(result.stdout, "DOC-PATH: the document names a source file that does not exist (" + missing + ") at docs/제안서.md:1. Fix: search the document for that path, then write the new path of the file or delete the reference.\n");
});

// Review round 2 of silent-green-guards: with a pathspec switch exported, git ls-files '*.md' lists only a file named
// "*.md", so the scan judged no document and the run passed.
test("run-checks --all reports a dangling path although a git pathspec switch is exported", (t) => {
  const { repo, runChecks } = sandbox(t);
  fs.rmSync(path.join(repo, SOURCE));
  for (const env of [{}, { GIT_LITERAL_PATHSPECS: "1" }, { GIT_NOGLOB_PATHSPECS: "1" }, { GIT_GLOB_PATHSPECS: "1" }, { GIT_ICASE_PATHSPECS: "1" }]) {
    const result = runChecks(env);
    const label = JSON.stringify(env) + ": " + result.stdout + result.stderr;
    assert.equal(result.status, 1, label);
    assert.match(result.stdout + result.stderr, /^DOC-PATH: the document names a source file that does not exist \(parentodo-ios\/Parentodo\/Sources\/Models\/Foo\.swift\) at docs\/Foo\.md:1\. Fix: /m, label);
  }
});

test("the script leaves no scratch folder behind, on a pass or on a stop", (t) => {
  const { script } = sandbox(t);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-doc-source-paths-tmp-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  assert.equal(script({ TMPDIR: tmp }).status, 0);
  assert.equal(script({ TMPDIR: tmp, GIT_DIR: "/nonexistent" }).status, 1);
  assert.deepEqual(fs.readdirSync(tmp), []);
});
