const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");

const { scanSwift, scanJs, scan, RULES } = require("./check-test-no-skip.js");
const lib = require("./test-hygiene-lib.js");

const swift = (...lines) => lines.join("\n");
const rules = (findings) => findings.map((f) => f.rule + ":" + f.line);
const P = "parentodo-ios/ParentodoTests/FooTests.swift";

// No commit in git history ever added a skipped Swift test, so these fixtures are written to match
// the forms the receipt gate already treats as "disabled" (c867e90e, 394852bb). Each one is a way an agent
// can turn a test off without deleting it.
test("Swift: XCTSkip and friends are blocked", () => {
  const text = swift("final class A: XCTestCase {", "  func test_a() throws {", '    throw XCTSkip("later")', "  }", "}");
  assert.deepEqual(rules(scanSwift(P, text)), ["TEST_NO_SKIP:3"]);
  assert.deepEqual(rules(scanSwift(P, "try XCTSkipIf(flag)")), ["TEST_NO_SKIP:1"]);
  assert.deepEqual(rules(scanSwift(P, "XCTExpectFailure { }")), ["TEST_NO_SKIP:1"]);
  assert.deepEqual(rules(scanSwift(P, "withKnownIssue { }")), ["TEST_NO_SKIP:1"]);
});

test("Swift: @Test(.disabled) is blocked, also when the trait wraps onto the next line", () => {
  const one = swift('@Test("x", .disabled("flaky"))', "func x() {}");
  assert.deepEqual(rules(scanSwift(P, one)).filter((r) => r.startsWith("TEST_NO_SKIP")), ["TEST_NO_SKIP:1"]);
  const wrapped = swift('@Test("x",', "  arguments: [1, 2],", '  .disabled("later")', ")", "func x(_ v: Int) { #expect(v > 0) }");
  assert.deepEqual(rules(scanSwift(P, wrapped)), ["TEST_NO_SKIP:1"]);
  assert.deepEqual(rules(scanSwift(P, '@Suite("S", .enabled(if: false))\nstruct S {}')), ["TEST_NO_SKIP:1"]);
});

test("Swift: SwiftUI .disabled(true) in a test body is not a skipped test", () => {
  const text = swift('@Test("button looks off")', "func off() {", '  let b = DSButton("x") {}.disabled(true)', "  #expect(b != nil)", "}");
  assert.deepEqual(scanSwift(P, text), []);
});

test("Swift: a conditional suite is tracked by the ratchet, not silently allowed", () => {
  assert.deepEqual(rules(scanSwift(P, '@Suite("S", .serialized, .enabled(if: ScreenCapture.isRequested))\nstruct S {}')), ["TEST_ENABLED_IF:1"]);
});

test("Swift: #if false, commented-out tests and empty tests are blocked", () => {
  assert.deepEqual(rules(scanSwift(P, "#if false\nfunc test_a() { XCTAssertEqual(1, 2) }\n#endif")), ["TEST_NO_SKIP:1"]);
  assert.deepEqual(rules(scanSwift(P, "// @Test(\"a\")\n// func a() {}")), ["TEST_NO_COMMENTED_OUT:1"]);
  assert.deepEqual(rules(scanSwift(P, "    // func test_old() {")), ["TEST_NO_COMMENTED_OUT:1"]);
  assert.deepEqual(rules(scanSwift(P, '@Test("a")\nfunc a() {\n}')), ["TEST_NO_EMPTY_BODY:1"]);
  assert.deepEqual(rules(scanSwift(P, "func test_a() {\n    // TODO\n}")), ["TEST_NO_EMPTY_BODY:1"]);
});

test("Swift: a normal test and a mention in a comment pass", () => {
  const text = swift("/// do not use XCTSkip here", '@Test("a")', "func a() { #expect(1 + 1 == 2) }");
  assert.deepEqual(scanSwift(P, text), []);
});

const J = "scripts/foo.test.js";
test("JS: skip, todo, only, x-prefixed and option forms are blocked", () => {
  for (const line of [
    'test.skip("a", () => { run(); });',
    '  it.todo("a");',
    'describe.only("a", () => { run(); });',
    'xit("a", () => { run(); });',
    '  await t.test("a", { skip: true }, () => { run(); });',
    'test("a", { todo: "later" }, () => { run(); });',
    "  t.skip();",
  ]) {
    assert.deepEqual(rules(scanJs(J, line)), ["TEST_NO_SKIP:1"], line);
  }
});

test("JS: a conditional skip option and a fixture string are not flagged", () => {
  assert.deepEqual(scanJs(J, 'test("a", { skip: !process.env.EMULATOR }, () => { run(); });'), []);
  assert.deepEqual(scanJs(J, "const head = 'test" + ".skip(\"one\", () => { run(); });';"), []);
});

test("JS: a commented-out test and an empty test are blocked", () => {
  assert.deepEqual(rules(scanJs(J, '// test("a", () => {')), ["TEST_NO_COMMENTED_OUT:1"]);
  assert.deepEqual(rules(scanJs(J, 'test("a", () => {});')), ["TEST_NO_EMPTY_BODY:1"]);
});

test("xctestplan: skippedTests is blocked", () => {
  assert.deepEqual(rules(scan("parentodo-ios/Parentodo.xctestplan", '  "skippedTests" : [\n    "FooTests"\n  ]')), ["TEST_NO_SKIP:1"]);
});

test("every rule carries a fix a non-engineer can follow", () => {
  for (const rule of Object.values(RULES)) assert.match(rule.fix, /\S{4,}/);
});

test("today's tree passes with the committed baseline (--all)", () => {
  const run = spawnSync(process.execPath, [path.join(__dirname, "check-test-no-skip.js"), "--all"], { encoding: "utf8" });
  assert.equal(run.status, 0, run.stdout + run.stderr);
});

function tempRepo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "no-skip-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const g = (...a) => execFileSync("git", a, { cwd: dir, stdio: "ignore" });
  g("init", "-q");
  g("config", "user.email", "t@t");
  g("config", "user.name", "t");
  return { dir, g };
}

test("--staged reads the index, blocks a new skip, and the message names the fix", (t) => {
  const { dir, g } = tempRepo(t);
  const rel = "parentodo-ios/ParentodoTests/NewTests.swift";
  fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
  fs.writeFileSync(path.join(dir, rel), 'func test_a() throws {\n  throw XCTSkip("x")\n}\n');
  g("add", rel);
  fs.writeFileSync(path.join(dir, rel), "func test_a() { XCTAssertEqual(1, 1) }\n");
  const lines = [];
  const baselineFile = path.join(dir, "baseline.json");
  fs.writeFileSync(baselineFile, JSON.stringify({ baseline: {} }));
  const code = lib.runCli({ argv: ["--staged"], scan, rules: RULES, baselineFile, baselineName: "baseline.json", root: dir, out: (l) => lines.push(l) });
  assert.equal(code, 1);
  assert.match(lines[0], /^TEST_NO_SKIP: .* at parentodo-ios\/ParentodoTests\/NewTests\.swift:2\. Fix: /);
});

test("ratchet: growth fails, equal and shrink pass", () => {
  const rulesTable = { TEST_NO_SKIP: { what: "w", fix: "f", tool: "t.js" } };
  const run = (n, allowed) =>
    lib.ratchet({
      findings: Array.from({ length: n }, (_, i) => ({ file: "a.swift", rule: "TEST_NO_SKIP", line: i + 1 })),
      scanned: ["a.swift"],
      rules: rulesTable,
      baseline: allowed ? { TEST_NO_SKIP: { "a.swift": { count: allowed, reason: "r" } } } : {},
      baselineName: "b.json",
      mode: "all",
    });
  assert.equal(run(2, 2).length, 0);
  assert.match(run(3, 2)[0], /allows 2/);
  assert.deepEqual(run(1, 2), []); // fix round 1: a pure decrease passes without editing the baseline
  assert.deepEqual(run(0, 2), []); // a clean file with a stale entry passes too
  assert.match(run(1, 0)[0], /^TEST_NO_SKIP: w at a\.swift:1\./);
});
