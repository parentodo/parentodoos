const assert = require("node:assert/strict");
const test = require("node:test");

const { compare, suiteStructs, testNames } = require("./check-split-equivalence.js");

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
  assert.deepEqual(names, ["js: double", "js: single", "js: sub", "js: tick", "js: wrapped"]);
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
