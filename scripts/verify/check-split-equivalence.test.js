const assert = require("node:assert/strict");
const test = require("node:test");

const { compare, suiteStructs, testNames, parseRenames } = require("./check-split-equivalence.js");

const swift = (...lines) => lines.join("\n");

const suite = (name, structName, testFns) =>
  swift(
    'import Testing',
    `@Suite("${name}")`,
    `struct ${structName} {`,
    ...testFns.flatMap((fn) => [`    @Test("${fn}")`, `    func ${fn}() {`, "    }"]),
    "}",
  );

const P = (file) => `parentodo-ios/ParentodoTests/${file}`;

test("a split that keeps every test passes", () => {
  const baseFiles = { [P("Big.swift")]: suite("Big", "BigTests", ["alpha", "beta"]) };
  const headFiles = {
    [P("Alpha.swift")]: suite("Alpha", "AlphaTests", ["alpha"]),
    [P("Beta.swift")]: suite("Beta", "BetaTests", ["beta"]),
  };
  const result = compare(baseFiles, headFiles);
  assert.deepEqual(result.missing, []);
  assert.deepEqual(result.duplicates, []);
  assert.equal(result.baseCount, 2);
  assert.equal(result.headCount, 2);
});

test("a dropped test is reported with the file it came from", () => {
  const baseFiles = { [P("Big.swift")]: suite("Big", "BigTests", ["alpha", "beta"]) };
  const headFiles = { [P("Alpha.swift")]: suite("Alpha", "AlphaTests", ["alpha"]) };
  const result = compare(baseFiles, headFiles);
  assert.equal(result.missing.length, 1);
  assert.equal(result.missing[0].name, "beta");
  assert.equal(result.missing[0].file, P("Big.swift"));
});

test("one suite struct declared in two files is reported", () => {
  const headFiles = {
    [P("A.swift")]: suite("Same", "SameTests", ["alpha"]),
    [P("B.swift")]: suite("Same copy", "SameTests", ["beta"]),
  };
  const result = compare({}, headFiles);
  assert.equal(result.duplicates.length, 1);
  assert.equal(result.duplicates[0].name, "SameTests");
  assert.equal(result.duplicates[0].files.length, 2);
});

test("XCTest-style functions count only when they start with test", () => {
  const files = {
    [P("UI.swift")]: swift(
      "import XCTest",
      "final class LoginUITests: XCTestCase {",
      "    func testOnboarding() {",
      "    }",
      "    func helper() {",
      "    }",
      "}",
    ),
  };
  const names = testNames(files);
  assert.ok(names.has("testOnboarding"));
  assert.ok(!names.has("helper"));
});

test("a private fixture struct is not a suite struct", () => {
  const files = {
    [P("Fixture.swift")]: swift(
      "private struct Fixture {",
      "}",
      '@Suite("S")',
      "struct STests {",
      '    @Test("a")',
      "    func alpha() {",
      "    }",
      "}",
    ),
  };
  assert.deepEqual([...suiteStructs(files).keys()], ["STests"]);
});

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const SCRIPT = path.join(__dirname, "check-split-equivalence.js");

test("JS test titles in all quote styles are extracted, keyed by title", () => {
  const files = {
    "scripts/a.test.js": [
      'test("double", () => {});',
      "  it('single', () => {});",
      "test(`tick`, () => {});",
      "test(`tick ${1}`, () => {});",
      "test(",
      '  "wrapped",',
      "  () => {},",
      ");",
      "  await t.test('sub', () => {});",
      "const fixture = 'test(\"inside string\", 1)';",
    ].join("\n"),
  };
  const names = [...testNames(files).keys()].sort();
  assert.deepEqual(names, ["js: double", "js: single", "js: sub", "js: tick", "js: tick ${}", "js: wrapped"]);
});

test("a JS title moved to another file is not reported missing, a vanished one is", () => {
  const base = { "scripts/a.test.js": 'test("one", () => {});\ntest("two", () => {});' };
  const moved = { "scripts/a.test.js": 'test("one", () => {});', "scripts/b.test.js": 'test("two", () => {});' };
  assert.deepEqual(compare(base, moved).missing, []);
  const gone = compare(base, { "scripts/a.test.js": 'test("one", () => {});' });
  assert.equal(gone.missing.length, 1);
  assert.equal(gone.missing[0].name, "js: two");
});

test("the CLI inspects the git toplevel of the working directory, not the script's own repo", () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-"));
  try {
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
      GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
    const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    sh("init", "-q", "-b", "main");
    fs.mkdirSync(path.join(repo, "functions/test"), { recursive: true });
    fs.writeFileSync(path.join(repo, "functions/test/a.test.js"), 'test("one", () => {});\ntest("two", () => {});\n');
    sh("add", "-A"); sh("commit", "-q", "-m", "base");
    fs.writeFileSync(path.join(repo, "functions/test/a.test.js"), 'test("one", () => {});\n');
    sh("add", "-A"); sh("commit", "-q", "-m", "drop");
    const result = spawnSync("node", [SCRIPT, "HEAD~1", "HEAD"], { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 1, result.stdout);
    assert.match(result.stdout, /ERROR test 'js: two' exists in HEAD~1/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

test("UI test Swift names are tracked like unit tests", () => {
  const ui = "parentodo-ios/ParentodoUITests/Flow.swift";
  const base = { [ui]: "final class F: XCTestCase {\n    func testFlow() {\n    }\n}" };
  assert.equal(compare(base, {}).missing[0].name, "testFlow");
});

const dropped = (before, after, file = "scripts/a.test.js") => compare({ [file]: before }, { [file]: after }).missing.map((m) => m.name);
const SW = P("A.swift");

test("a JS test turned into test.skip, it.skip or test.todo counts as removed", () => {
  const base = 'test("one", () => {});\nit("two", () => {});\ntest("three", () => {});';
  const head = 'test.skip("one", () => {});\nit.skip("two", () => {});\ntest.todo("three");';
  assert.deepEqual(dropped(base, head), ["js: one", "js: three", "js: two"]);
});

test("a JS test wrapped in a block comment counts as removed, line structure survives", () => {
  const base = 'test("one", () => {});\ntest("two", () => {});';
  const head = '/*\ntest("one", () => {});\n*/\ntest("two", () => {});';
  assert.deepEqual(dropped(base, head), ["js: one"]);
});

test("a JS test under describe.skip or describe.todo counts as removed", () => {
  const base = 'describe("g", () => {\n  test("one", () => {});\n});\ntest("outside", () => {});';
  const head = 'describe.skip("g (a) ", () => {\n  test("one", () => {});\n});\ntest("outside", () => {});';
  assert.deepEqual(dropped(base, head), ["js: one"]);
  assert.deepEqual(dropped(base, head.replace("describe.skip", "suite.todo")), ["js: one"]);
});

test("a JS test with a skip or todo option counts as removed", () => {
  const base = 'test("one", () => {});\ntest("two", () => {});\ntest("three", () => {});';
  const head = 'test("one", { skip: true }, () => {});\ntest("two", { todo: "later" }, () => {});\ntest("three", { skip: false }, () => {});';
  assert.deepEqual(dropped(base, head), ["js: one", "js: two"]);
});

test("a nested subtest's skip option does not disable its parent", () => {
  const base = 'test("outer", async (t) => {\n  await t.test("inner", () => {});\n});';
  const head = 'test("outer", async (t) => {\n  await t.test("inner", { skip: true }, () => {});\n});';
  assert.deepEqual(dropped(base, head), ["js: inner"]);
});

test("a title that merely mentions skip, and glob text in strings, still count", () => {
  const text = 'test("skip the button", () => {});\nconst g = "scripts/**/*.test.js";\ntest("after the glob", () => {});';
  assert.deepEqual([...testNames({ "scripts/a.test.js": text }).keys()].sort(), ["js: after the glob", "js: skip the button"]);
});

test("a test that is already skipped on both sides is not reported", () => {
  const text = 'test.skip("one", () => {});\ntest("two", () => {});';
  assert.deepEqual(dropped(text, text), []);
});

const swiftFn = (name, attrs = ['    @Test("x")']) => [...attrs, `    func ${name}() {`, "    }", ""].join("\n");

test("a Swift @Test func wrapped in a block comment, nested ones included, counts as removed", () => {
  const base = `struct S {\n${swiftFn("alpha")}${swiftFn("beta")}}`;
  assert.deepEqual(dropped(base, `struct S {\n/*\n${swiftFn("alpha")}*/\n${swiftFn("beta")}}`, SW), ["alpha"]);
  assert.deepEqual(dropped(base, `struct S {\n/* outer /* inner */ still comment\n${swiftFn("alpha")}*/\n${swiftFn("beta")}}`, SW), ["alpha"]);
});

test("a Swift @Test with .disabled counts as removed, attributes may span lines", () => {
  const base = `struct S {\n${swiftFn("alpha")}${swiftFn("beta")}}`;
  const head = `struct S {\n${swiftFn("alpha", ['    @Test("x", .disabled("flaky"))'])}${swiftFn("beta", ['    @Test("x",', "          .tags(.slow),", '          .disabled("later"))'])}}`;
  assert.deepEqual(dropped(base, head, SW), ["alpha", "beta"]);
});

test("a Swift func inside #if false counts as removed, the #else branch stays live", () => {
  const base = `struct S {\n${swiftFn("alpha")}${swiftFn("beta")}}`;
  const head = `struct S {\n#if false\n#if DEBUG\n#endif\n${swiftFn("alpha")}#else\n${swiftFn("beta")}#endif\n}`;
  assert.deepEqual(dropped(base, head, SW), ["alpha"]);
});

test("a Swift test whose body only skips counts as removed", () => {
  const base = "final class T: XCTestCase {\n    func testA() {\n    }\n    func testB() {\n    }\n    func testC() {\n    }\n}";
  const head = [
    "final class T: XCTestCase {",
    "    func testA() throws {",
    '        throw XCTSkip("later")',
    "    }",
    "    func testB() throws {",
    "        try XCTSkipIf(true)",
    "    }",
    "    func testC() throws {",
    "        try XCTSkipIf(flag)",
    "    }",
    "}",
  ].join("\n");
  assert.deepEqual(dropped(base, head, P("UI.swift")), ["testA", "testB"]);
});

test("a one-line @Test func counts, so deleting or disabling it is reported", () => {
  const base = "struct S {\n    @Test func alpha() {\n    }\n    @Test(.tags(.fast)) func beta() {\n    }\n    @MainActor @Test func gamma() async {\n    }\n}";
  const head = "struct S {\n    @Test(.disabled()) func alpha() {\n    }\n    @Test(.tags(.fast)) func beta() {\n    }\n}";
  assert.deepEqual(dropped(base, head, SW), ["alpha", "gamma"]);
});

test("a test nested deeper than one level counts", () => {
  const base = "struct Outer {\n    struct Inner {\n        @Test func deep() {\n        }\n    }\n}";
  assert.deepEqual(dropped(base, "struct Outer {\n}", SW), ["deep"]);
});

test("a @Suite with .disabled disables every test it declares, and only those", () => {
  const body = (attr) => `${attr}\nstruct Off {\n    @Test func alpha() {\n    }\n    struct Nested {\n        @Test func beta() {\n        }\n    }\n}\nstruct On {\n    @Test func gamma() {\n    }\n}`;
  assert.deepEqual(dropped(body('@Suite("off")'), body('@Suite("off", .disabled("later"))'), SW), ["alpha", "beta"]);
  assert.deepEqual(dropped(body("@Suite"), body("@Suite(.disabled()) @MainActor"), SW), ["alpha", "beta"]);
});

const A = "scripts/a.test.js";
const renameBase = { [A]: 'test("old name", () => {});\ntest("keep", () => {});' };
const renameHead = { [A]: 'test("new name", () => {});\ntest("keep", () => {});' };
const entry = (over = {}) => ({ file: A, from: "js: old name", to: "js: new name", reason: "flaky bound removed", commit: "abc1234", ...over });

test("a dropped name with an exact rename entry whose target exists in the same file is accepted", () => {
  const result = compare(renameBase, renameHead, [entry()]);
  assert.deepEqual(result.missing, []);
  assert.deepEqual(result.renameErrors, []);
});

test("a dropped name with no rename entry is still reported", () => {
  const result = compare(renameBase, renameHead, []);
  assert.deepEqual(result.missing.map((m) => m.name), ["js: old name"]);
  assert.deepEqual(result.renameErrors, []);
});

test("a rename entry whose target is missing in head fails and does not excuse the drop", () => {
  const result = compare(renameBase, { [A]: 'test("keep", () => {});' }, [entry()]);
  assert.equal(result.missing.length, 1);
  assert.equal(result.renameErrors.length, 1);
  assert.match(result.renameErrors[0], /"to".*js: new name.*missing/);
});

test("a rename entry whose target exists only in another file fails", () => {
  const head = { [A]: 'test("keep", () => {});', "scripts/b.test.js": 'test("new name", () => {});' };
  const result = compare(renameBase, head, [entry()]);
  assert.equal(result.missing.length, 1);
  assert.equal(result.renameErrors.length, 1);
});

test("a stale rename entry whose from name still exists fails", () => {
  const head = { [A]: 'test("old name", () => {});\ntest("new name", () => {});' };
  const result = compare(renameBase, head, [entry()]);
  assert.equal(result.renameErrors.length, 1);
  assert.match(result.renameErrors[0], /"from".*still exists/);
});

test("a rename entry for a file other than the one that lost the name does not excuse it", () => {
  const result = compare(renameBase, renameHead, [entry({ file: "scripts/b.test.js" })]);
  assert.equal(result.missing.length, 1);
});

test("no wildcard: a pattern in from excuses nothing", () => {
  const result = compare(renameBase, renameHead, [entry({ from: "js: old*" })]);
  assert.equal(result.missing.length, 1);
});

test("parseRenames requires every field as a non-empty string and an array", () => {
  assert.deepEqual(parseRenames("[]"), { entries: [], errors: [] });
  assert.equal(parseRenames("{}").errors.length, 1);
  assert.equal(parseRenames("not json").errors.length, 1);
  assert.equal(parseRenames(JSON.stringify([entry({ reason: "" })])).errors.length, 1);
  const { reason, ...noReason } = entry();
  assert.equal(parseRenames(JSON.stringify([noReason])).errors.length, 1);
  assert.deepEqual(parseRenames(JSON.stringify([entry()])).errors, []);
});

// Pins from the reviews of fix/guide-today-fallback and fix/ios-shift-today (2026-11-25).
test("a rename entry whose target already existed in base fails and does not excuse the drop", () => {
  const base = { [A]: 'test("old name", () => {});\ntest("new name", () => {});' };
  const head = { [A]: 'test("new name", () => {});' };
  const result = compare(base, head, [entry()]);
  assert.deepEqual(result.missing.map((m) => m.name), ["js: old name"]);
  assert.equal(result.renameErrors.length, 1);
  assert.match(result.renameErrors[0], /rename entry 'js: old name' -> 'js: new name' \(scripts\/a\.test\.js\): "to" 'js: new name' is in head 1 time\(s\), but base has it 1 time\(s\) and 1 entr\(ies\) rename into it, so head needs 2/);
});

// Pin from the train-1 review (2026-11-26): a per-file rule let a drop pass as a rename into a test moved from b.
test("a rename into a name another file has in base fails, even when that file's test moved into the renamed file", () => {
  const base = { [A]: 'test("old name", () => {});', "scripts/b.test.js": 'test("new name", () => {});' };
  const head = { [A]: 'test("new name", () => {});', "scripts/b.test.js": "" };
  const result = compare(base, head, [entry()]);
  assert.deepEqual(result.missing.map((m) => m.name), ["js: old name"]);
  assert.equal(result.renameErrors.length, 1);
  assert.match(result.renameErrors[0], /"to" 'js: new name' is in head 1 time\(s\), but base has it 1 time\(s\)/);
});

test("an old rename entry whose from is not in base stays valid", () => {
  const result = compare(renameHead, renameHead, [entry()]);
  assert.deepEqual(result.missing, []);
  assert.deepEqual(result.renameErrors, []);
});

test("two rename entries into the same name both fail and excuse neither drop", () => {
  const base = { [A]: 'test("old name", () => {});\ntest("other name", () => {});' };
  const result = compare(base, renameHead, [entry(), entry({ from: "js: other name" })]);
  assert.deepEqual(result.missing.map((m) => m.name), ["js: old name", "js: other name"]);
  assert.equal(result.renameErrors.length, 2);
  for (const error of result.renameErrors) assert.match(error, /"to" 'js: new name' is in head 1 time\(s\), but base has it 0 time\(s\) and 2 entr\(ies\) rename into it, so head needs 2/);
});

// pre-commit runs scripts/verify/run-checks.sh --staged. This builds a repo with the real runner, the real checker and
// every check in checks.d that reads test renames, and stages a rename.
function hookRepo(t) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-hook-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
  const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
  const verify = path.dirname(SCRIPT);
  const copy = (from, to) => {
    fs.mkdirSync(path.dirname(path.join(repo, to)), { recursive: true });
    fs.copyFileSync(from, path.join(repo, to));
  };
  copy(path.join(verify, "run-checks.sh"), "scripts/verify/run-checks.sh");
  copy(SCRIPT, "scripts/verify/check-split-equivalence.js");
  copy(path.join(verify, "lib", "changed-paths.js"), "scripts/verify/lib/changed-paths.js");
  copy(path.join(verify, "../../functions/tools/js-tokens.js"), "functions/tools/js-tokens.js");
  copy(path.join(verify, "checks.d", "README"), "scripts/verify/checks.d/README");
  for (const name of fs.readdirSync(path.join(verify, "checks.d")).filter((n) => /rename|split/.test(n))) {
    copy(path.join(verify, "checks.d", name), `scripts/verify/checks.d/${name}`);
  }
  sh("init", "-q", "-b", "main");
  fs.writeFileSync(path.join(repo, A), 'test("old name", () => {});\ntest("keep", () => {});\n');
  sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "base");
  const runChecks = () => spawnSync("bash", ["scripts/verify/run-checks.sh", "--staged"], { cwd: repo, encoding: "utf8", env });
  return { repo, sh, runChecks };
}

test("pre-commit refuses a staged test rename with no rename entry and accepts it with one", (t) => {
  const { repo, sh, runChecks } = hookRepo(t);
  fs.writeFileSync(path.join(repo, A), 'test("new name", () => {});\ntest("keep", () => {});\n');
  sh("add", A);
  const refused = runChecks();
  assert.equal(refused.status, 1, `a staged rename with no entry must fail pre-commit: ${refused.stdout}${refused.stderr}`);
  assert.match(refused.stdout + refused.stderr, /TEST_RENAME: test 'js: old name' is in HEAD but gone from the staged change at scripts\/a\.test\.js:1\. Fix: /);

  fs.writeFileSync(path.join(repo, "scripts/verify/split-equivalence-renames.json"), JSON.stringify([entry({ commit: "0000000" })], null, 2));
  sh("add", "-A");
  const accepted = runChecks();
  assert.equal(accepted.status, 0, accepted.stdout + accepted.stderr);
});

// git lists a staged rename under its new path only; a test file moved to a path that holds no tests must still count.
test("pre-commit refuses a test file moved to a path outside the test roots", (t) => {
  const { repo, sh, runChecks } = hookRepo(t);
  sh("mv", A, "scripts/a.helper.js");
  const refused = runChecks();
  assert.equal(refused.status, 1, `a moved-out test file must fail pre-commit: ${refused.stdout}${refused.stderr}`);
  assert.match(refused.stdout + refused.stderr, /TEST_RENAME: test 'js: old name' is in HEAD but gone from the staged change at scripts\/a\.test\.js:1\./);
});

// Review r1 of fix/split-equivalence-early: --all passed silently in a clone without a local dev/build.
function pushedDrop(t, refs) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-all-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
  const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
  sh("init", "-q", "-b", "lane");
  fs.mkdirSync(path.join(repo, "scripts"), { recursive: true });
  fs.writeFileSync(path.join(repo, A), 'test("old name", () => {});\ntest("keep", () => {});\n');
  sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "base");
  for (const ref of refs) sh("update-ref", ref, "HEAD");
  fs.writeFileSync(path.join(repo, A), 'test("keep", () => {});\n');
  sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "drop");
  return spawnSync("node", [SCRIPT, "--all"], { cwd: repo, encoding: "utf8", env });
}

test("--all compares with origin/dev/build when there is no local dev/build", (t) => {
  const result = pushedDrop(t, ["refs/remotes/origin/dev/build"]);
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stdout, /TEST_RENAME: test 'js: old name' is in [0-9a-f]{12} but gone from HEAD at scripts\/a\.test\.js:1\./);
});

test("--all fails, and says how to fix it, when neither dev/build nor origin/dev/build exists", (t) => {
  const result = pushedDrop(t, []);
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stdout, /TEST_RENAME: neither dev\/build nor origin\/dev\/build is in this clone, so the tests of HEAD cannot be compared with the landing base, at scripts\/verify\/check-split-equivalence\.js:1\. Fix: git fetch origin dev\/build/);
});

// Review r2: the first ref that existed won, so a stale local dev/build hid a newer origin/dev/build (and the other
// way round). A test that landed after the stale point and that HEAD drops must be red in both directions.
function staleAndNewer(t, staleRef, newerRef) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-stale-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
  const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
  const commit = (text, msg) => {
    fs.writeFileSync(path.join(repo, A), text);
    sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", msg);
  };
  sh("init", "-q", "-b", "lane");
  fs.mkdirSync(path.join(repo, "scripts"), { recursive: true });
  commit('test("keep", () => {});\n', "base");
  sh("update-ref", staleRef, "HEAD");
  commit('test("keep", () => {});\ntest("landed later", () => {});\n', "a test lands");
  sh("update-ref", newerRef, "HEAD");
  commit('test("keep", () => {});\n', "lane drops it");
  return spawnSync("node", [SCRIPT, "--all"], { cwd: repo, encoding: "utf8", env });
}

for (const [stale, newer] of [["refs/heads/dev/build", "refs/remotes/origin/dev/build"], ["refs/remotes/origin/dev/build", "refs/heads/dev/build"]]) {
  test(`--all compares with the newer base: ${stale.split("/").slice(2).join("/")} stale, ${newer.split("/").slice(2).join("/")} newer`, (t) => {
    const result = staleAndNewer(t, stale, newer);
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(result.stdout, /TEST_RENAME: test 'js: landed later' is in [0-9a-f]{12} but gone from HEAD at scripts\/a\.test\.js:2\./);
  });
}

// Review r3: (1) with diverged local and origin dev/build and a lane that holds both tips, git merge-base without
// --all printed one of the two bases, so a test only the other tip had could be dropped; (2) a push of dev/build
// compared HEAD with itself.
function scratch(t) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-r3-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
  for (const name of ["PARENTODO_PUSH_REF", "PARENTODO_PUSH_BASE"]) delete env[name];
  const sh = (...args) => { const r = spawnSync("git", ["-c", "core.hooksPath=/dev/null", ...args], { cwd: repo, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const commit = (file, text, msg) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), text);
    sh("add", "-A"); sh("commit", "-q", "-m", msg);
    return sh("rev-parse", "HEAD");
  };
  const all = (extra = {}) => spawnSync("node", [SCRIPT, "--all"], { cwd: repo, encoding: "utf8", env: { ...env, ...extra } });
  sh("init", "-q", "-b", "base");
  const base = commit(A, 'test("keep", () => {});\n', "base");
  return { repo, sh, commit, all, base };
}

for (const side of ["origin/dev/build", "dev/build"]) {
  test(`--all judges every merge base: a lane that holds both diverged tips cannot drop a test only ${side} has`, (t) => {
    const r = scratch(t);
    const [withTest, other] = side === "dev/build" ? ["refs/heads/dev/build", "refs/remotes/origin/dev/build"] : ["refs/remotes/origin/dev/build", "refs/heads/dev/build"];
    r.sh("checkout", "-q", "-b", "with-test", r.base);
    r.commit(A, 'test("keep", () => {});\ntest("only one side", () => {});\n', "a test lands on one side");
    r.sh("update-ref", withTest, "HEAD");
    r.sh("checkout", "-q", "-b", "lane", r.base);
    r.commit("notes.txt", "other side\n", "the other side moves");
    r.sh("update-ref", other, "HEAD");
    r.sh("merge", "-q", "--no-edit", "with-test");
    r.commit(A, 'test("keep", () => {});\n', "lane drops it");
    assert.equal(r.sh("merge-base", "--all", "HEAD", "dev/build", "origin/dev/build").split("\n").length, 2);
    const result = r.all();
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(result.stdout, /TEST_RENAME: test 'js: only one side' is in [0-9a-f]{12} but gone from HEAD at scripts\/a\.test\.js:2\./);
  });
}

test("--all on a push of dev/build compares with the remote side of the push, never with HEAD itself", (t) => {
  const r = scratch(t);
  r.commit(A, 'test("keep", () => {});\ntest("landed", () => {});\n', "landed");
  const remote = r.sh("rev-parse", "HEAD");
  r.sh("update-ref", "refs/remotes/origin/dev/build", remote);
  r.sh("checkout", "-q", "-b", "dev/build");
  r.commit(A, 'test("keep", () => {});\n', "a local merge drops a test");
  const pushed = r.all({ PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: remote });
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stdout, /TEST_RENAME: test 'js: landed' is in [0-9a-f]{12} but gone from HEAD/);
  const plain = r.all();
  assert.equal(plain.status, 1, "HEAD at the dev/build tip uses origin/dev/build: " + plain.stdout);
  r.sh("update-ref", "-d", "refs/remotes/origin/dev/build");
  const alone = r.all();
  assert.equal(alone.status, 1, alone.stdout);
  assert.match(alone.stdout, /TEST_RENAME: HEAD is the tip of dev\/build and no remote side of the push is known/);
});

// 2026-11-27: a lane push of integ/2026-11-27-tD, whose head was the local dev/build tip, was judged against a stale
// origin/dev/build, so a rename entry that had landed earlier with a wrong "commit" (e5ea694b for a drop made in
// dbe980c2) refused the push. Pre-push sets PARENTODO_PUSH_REF to the lane ref and PARENTODO_PUSH_BASE to "".
const LANE_PUSH = { PARENTODO_PUSH_REF: "refs/heads/integ/train", PARENTODO_PUSH_BASE: "" };
function droppedWithWrongCommit(t) {
  const r = scratch(t);
  const stale = r.commit(A, 'test("keep", () => {});\ntest("old name", () => {});\n', "a test lands");
  r.sh("update-ref", "refs/remotes/origin/dev/build", stale);
  r.commit(A, 'test("keep", () => {});\ntest("new name", () => {});\n', "rename the test");
  const unrelated = r.commit("notes.txt", "x\n", "an unrelated commit");
  r.commit("scripts/verify/split-equivalence-renames.json", JSON.stringify([entry({ commit: unrelated })]), "the entry names the wrong commit");
  r.sh("checkout", "-q", "--detach");
  return { ...r, stale };
}

test("--all on a lane push whose head is the local dev/build tip judges nothing that already landed", (t) => {
  const r = droppedWithWrongCommit(t);
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  const pushed = r.all(LANE_PUSH);
  assert.equal(pushed.status, 0, pushed.stdout + pushed.stderr);
});

test("--all on a lane push still judges a head that has not landed, and an entry that excuses nothing fails", (t) => {
  const r = droppedWithWrongCommit(t);
  r.sh("update-ref", "refs/heads/dev/build", r.stale);
  const pushed = r.all(LANE_PUSH);
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stdout, /TEST_RENAME: rename entry 'js: old name' -> 'js: new name' \(scripts\/a\.test\.js\): "commit" '[0-9a-f]{40}' is not a commit of this change that removes the test/);
  assert.match(pushed.stdout, /TEST_RENAME: test 'js: old name' is in [0-9a-f]{12} but gone from HEAD at scripts\/a\.test\.js:2\./);
});

test("--all on a lane push of a head that has not landed fails on a removed test with no entry", (t) => {
  const r = scratch(t);
  r.sh("update-ref", "refs/heads/dev/build", r.base);
  r.commit(A, "", "the lane drops a test");
  const pushed = r.all(LANE_PUSH);
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stdout, /TEST_RENAME: test 'js: keep' is in [0-9a-f]{12} but gone from HEAD at scripts\/a\.test\.js:1\./);
});

// Attack r1: dev/build was read by its short name, so a tag or another ref of that name shadowed the branch.
const SHADOWS = { "a tag dev/build at HEAD": "refs/tags/dev/build", "refs/dev/build at HEAD": "refs/dev/build",
  "a branch origin/dev/build at HEAD": "refs/heads/origin/dev/build", "a tag dev/build above HEAD": "above" };
for (const [what, ref] of Object.entries(SHADOWS)) {
  test(`--all on a lane push reads the landing refs by full name: ${what} does not land a head`, (t) => {
    const r = scratch(t);
    r.sh("update-ref", "refs/heads/dev/build", r.base);
    r.commit(A, "", "the lane drops a test");
    const above = r.sh("commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "above");
    r.sh("update-ref", ref === "above" ? "refs/tags/dev/build" : ref, ref === "above" ? above : "HEAD");
    const pushed = r.all(LANE_PUSH);
    assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
    assert.match(pushed.stdout, /TEST_RENAME: test 'js: keep' is in [0-9a-f]{12} but gone from HEAD at scripts\/a\.test\.js:1\./);
  });
}

const protectedPush = (branch) => (t) => {
  const r = droppedWithWrongCommit(t);
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  const pushed = r.all({ PARENTODO_PUSH_REF: `refs/heads/${branch}`, PARENTODO_PUSH_BASE: r.stale });
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stdout, /TEST_RENAME: test 'js: old name' is in [0-9a-f]{12} but gone from HEAD/);
};
test("--all on a push of main whose head is the local dev/build tip still compares with origin/dev/build", protectedPush("main"));
test("--all on a push of prod/build whose head is the local dev/build tip still compares with origin/dev/build", protectedPush("prod/build"));

test("the CLI accepts a committed rename and fails once the entry goes stale", () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-"));
  try {
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
      GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
    const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    const run = (base = "HEAD~1") => spawnSync("node", [SCRIPT, base, "HEAD"], { cwd: repo, encoding: "utf8", env });
    sh("init", "-q", "-b", "main");
    fs.mkdirSync(path.join(repo, "scripts/verify"), { recursive: true });
    fs.writeFileSync(path.join(repo, A), 'test("old name", () => {});\n');
    sh("add", "-A"); sh("commit", "-q", "-m", "base");
    fs.writeFileSync(path.join(repo, A), 'test("new name", () => {});\n');
    sh("add", "-A"); sh("commit", "-q", "-m", "rename without entry");
    assert.equal(run().status, 1);
    fs.writeFileSync(path.join(repo, "scripts/verify/split-equivalence-renames.json"), JSON.stringify([entry({ commit: "0000000" })]));
    sh("add", "-A"); sh("commit", "-q", "--amend", "-m", "rename with entry");
    const renaming = sh("rev-parse", "HEAD").stdout.trim();
    fs.writeFileSync(path.join(repo, "scripts/verify/split-equivalence-renames.json"), JSON.stringify([entry({ commit: renaming })]));
    sh("add", "-A"); sh("commit", "-q", "-m", "set the sha");
    const ok = run("HEAD~2");
    assert.equal(ok.status, 0, ok.stdout);
    fs.writeFileSync(path.join(repo, "scripts/verify/split-equivalence-renames.json"), JSON.stringify([entry({ to: "js: nowhere", commit: renaming })]));
    sh("add", "-A"); sh("commit", "-q", "--amend", "-m", "bad entry");
    const bad = run("HEAD~2");
    assert.equal(bad.status, 1, bad.stdout);
    assert.match(bad.stdout, /rename entry/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

const TPL_LOOP = [
  'for (const subject of ["a", "b"]) {',
  "  test(`commit-msg refuses \"${subject}\" and shows the form to use`, () => {});",
  "}",
].join("\n");
const TPL_NAME = 'js: commit-msg refuses "${}" and shows the form to use';

test("a backtick title is read, with each interpolation as a placeholder", () => {
  const names = [...testNames({ "scripts/a.test.js": TPL_LOOP }).keys()];
  assert.deepEqual(names, [TPL_NAME]);
});

test("deleting a backtick test is reported as a dropped test", () => {
  const base = { "scripts/a.test.js": TPL_LOOP + '\ntest("kept", () => {});' };
  const head = { "scripts/a.test.js": 'test("kept", () => {});' };
  const result = compare(base, head);
  assert.deepEqual(result.missing.map((m) => m.name), [TPL_NAME]);
});

test("renaming a backtick test without an entry is reported", () => {
  const base = { "scripts/a.test.js": TPL_LOOP };
  const head = { "scripts/a.test.js": TPL_LOOP.replace("refuses", "rejects") };
  assert.deepEqual(compare(base, head).missing.map((m) => m.name), [TPL_NAME]);
});

test("each occurrence of one backtick identity counts: dropping one of two is reported", () => {
  const twice = "test(`rejects ${a}`, () => {});\ntest(`rejects ${b}`, () => {});";
  const once = "test(`rejects ${a}`, () => {});";
  const result = compare({ "scripts/a.test.js": twice }, { "scripts/a.test.js": once });
  assert.deepEqual(result.missing.map((m) => m.name), ["js: rejects ${}"]);
});

test("disabling a backtick test is a dropped test", () => {
  const base = { "scripts/a.test.js": "test(`x ${a}`, () => {});" };
  const head = { "scripts/a.test.js": "test.skip(`x ${a}`, () => {});" };
  assert.deepEqual(compare(base, head).missing.map((m) => m.name), ["js: x ${}"]);
});

test("a nested backtick string or a call with braces inside an interpolation does not end the title early", () => {
  const source = "test(`a ${f(`b ${g({ k: 1 })}`)} c`, () => {});";
  assert.deepEqual([...testNames({ "scripts/a.test.js": source }).keys()], ["js: a ${} c"]);
});

test("the repo's own backtick tests are all read (git-hooks.test.js loop)", () => {
  const file = "scripts/build/git-hooks.test.js";
  const text = fs.readFileSync(path.join(__dirname, "../..", file), "utf8");
  assert.ok([...testNames({ [file]: text }).keys()].includes(TPL_NAME));
});
