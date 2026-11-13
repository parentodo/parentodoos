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
