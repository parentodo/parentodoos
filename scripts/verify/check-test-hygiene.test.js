const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const { scan, RULES, BASELINE } = require("./check-test-hygiene.js");
const lib = require("./test-hygiene-lib.js");

const S = "parentodo-ios/ParentodoTests/FooTests.swift";
const rules = (findings) => findings.map((f) => f.rule + ":" + f.line);

// Fixtures below are lines copied from the commits that introduced each mistake.

test("TEST_TAUTOLOGY: the placeholder suite from before b422e161 is caught", () => {
  const text = [
    "import XCTest",
    "final class ScheduleShiftPastTargetTests: XCTestCase {",
    "    func test_retiredSortOrderWindowInvariantSuite() {",
    '        XCTAssertTrue(true, "sortOrder is independent from windowStart per docs/data-model-decisions.md")',
    "    }",
    "}",
  ].join("\n");
  assert.deepEqual(rules(scan(S, text)), ["TEST_TAUTOLOGY:4"]);
});

test("TEST_NO_SLEEP: the 40 second Task.sleep added in 6b325f27 is caught", () => {
  const text = "            group.addTask {\n                try await Task.sleep(nanoseconds: 40_000_000_000)\n            }";
  assert.deepEqual(rules(scan(S, text)), ["TEST_NO_SLEEP:2"]);
  assert.deepEqual(rules(scan(S, "Thread.sleep(forTimeInterval: 0.5)")), ["TEST_NO_SLEEP:1"]);
  assert.deepEqual(rules(scan(S, "usleep(1000)")), ["TEST_NO_SLEEP:1"]);
});

test("TEST_WALL_CLOCK: the Calendar.current day math from a31b517d is caught", () => {
  const text = "        let days = Calendar.current.dateComponents([.day], from: startDate, to: endDate).day ?? 0";
  assert.deepEqual(rules(scan(S, text)), ["TEST_WALL_CLOCK:1"]);
  assert.deepEqual(rules(scan(S, "let now = Date()")), ["TEST_WALL_CLOCK:1"]);
  assert.deepEqual(rules(scan(S, "let tz = TimeZone.current")), ["TEST_WALL_CLOCK:1"]);
});

test("a fixed date, a comment, and a word like Date(timeIntervalSince1970:) pass", () => {
  const text = [
    "// Task.sleep is banned here, and Date() too",
    "let d = Date(timeIntervalSince1970: 0)",
    'let c = Calendar(identifier: .gregorian)',
    "#expect(sum == 3)",
  ].join("\n");
  assert.deepEqual(scan(S, text), []);
});

test("JS: a fixed setTimeout wait is caught, a string fixture is not", () => {
  const J = "functions/test/x.test.js";
  assert.deepEqual(rules(scan(J, "    await new Promise((resolve) => setTimeout(resolve, 100));")), ["TEST_NO_SLEEP:1"]);
  assert.deepEqual(scan("scripts/x.test.js", '"    await new Promise((resolve) => setTimeout(resolve, 50));",'), []);
});

test("JS: real clock is checked in functions/test only", () => {
  assert.deepEqual(rules(scan("functions/test/x.test.js", "const now = new Date();")), ["TEST_WALL_CLOCK:1"]);
  assert.deepEqual(scan("scripts/x.test.js", "const now = Date.now();"), []);
});

test("every rule names a fix and the tool that updates its baseline", () => {
  for (const rule of Object.values(RULES)) {
    assert.match(rule.fix, /\S{4,}/);
    assert.equal(rule.tool, "check-test-hygiene.js");
  }
});

test("every baseline entry has a count and a reason", () => {
  assert.doesNotThrow(() => lib.loadBaseline(BASELINE));
});

test("a new sleep in a file that has none is blocked with file:line and a fix", () => {
  const messages = lib.ratchet({
    findings: scan(S, "func a() async throws {\n  try await Task.sleep(for: .milliseconds(100))\n}"),
    scanned: [S],
    rules: RULES,
    baseline: {},
    baselineName: "scripts/verify/test-hygiene-baseline.json",
    mode: "staged",
  });
  assert.equal(messages.length, 1);
  assert.match(messages[0], /^TEST_NO_SLEEP: .* at parentodo-ios\/ParentodoTests\/FooTests\.swift:2\. Fix: wait for the real event/);
});

test("a staged test-only fix that removes a baselined hit passes without a baseline edit", () => {
  const rulesTable = { TEST_WALL_CLOCK: { what: "w", fix: "f", tool: "t.js" } };
  const messages = lib.ratchet({
    findings: [{ file: "a.swift", rule: "TEST_WALL_CLOCK", line: 3 }],
    scanned: ["a.swift"],
    rules: rulesTable,
    baseline: { TEST_WALL_CLOCK: { "a.swift": { count: 2, reason: "r" } } },
    baselineName: "b.json",
    mode: "staged",
  });
  assert.deepEqual(messages, []);
});

test("allowlist reasons for the checks.d scripts name the runner file, not an imaginary hook", () => {
  const list = JSON.parse(fs.readFileSync(path.join(__dirname, "script-references-allowlist.json"), "utf8"));
  const mine = Object.entries(list).filter(([name]) => /checks\.d\/6[012]-/.test(name));
  assert.equal(mine.length, 3);
  for (const [name, entry] of mine) assert.match(entry.reason, /scripts\/verify\/run-checks\.sh/, name);
  // The node scripts are named by their checks.d wrapper, so they need no entry.
  assert.deepEqual(Object.keys(list).filter((name) => /check-(?:test-hygiene|test-no-skip|pinned-test-values)\.js|test-hygiene-lib\.js/.test(name)), []);
});

test("--update-baseline lowers a count and never raises one", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hyg-"));
  const file = path.join(dir, "b.json");
  fs.writeFileSync(
    file,
    JSON.stringify({ baseline: { TEST_NO_SLEEP: { "a.swift": { count: 3, reason: "r" }, "b.swift": { count: 1, reason: "r" }, "c.swift": { count: 2, reason: "r" } } } }),
  );
  lib.updateBaseline(file, [
    { file: "a.swift", rule: "TEST_NO_SLEEP", line: 1 },
    { file: "c.swift", rule: "TEST_NO_SLEEP", line: 1 },
    { file: "c.swift", rule: "TEST_NO_SLEEP", line: 2 },
    { file: "c.swift", rule: "TEST_NO_SLEEP", line: 3 },
    { file: "new.swift", rule: "TEST_NO_SLEEP", line: 1 },
  ]);
  const out = JSON.parse(fs.readFileSync(file, "utf8")).baseline.TEST_NO_SLEEP;
  assert.deepEqual(Object.keys(out).sort(), ["a.swift", "c.swift"]);
  assert.equal(out["a.swift"].count, 1);
  assert.equal(out["c.swift"].count, 2);
  fs.rmSync(dir, { recursive: true, force: true });
});

test("today's tree passes check-test-hygiene with the committed baseline (--all)", () => {
  // No wall-clock bound (owner order 2026-11-26): a load spike on the gate machine is not a defect of the check.
  const run = spawnSync(process.execPath, [path.join(__dirname, "check-test-hygiene.js"), "--all"], { encoding: "utf8" });
  assert.equal(run.status, 0, run.stdout + run.stderr);
});

// TEST_LINE_SCAN fixtures are files, so this test file holds no split("\n") of its own.
const fixture = (name) => fs.readFileSync(path.join(__dirname, "fixtures", "test-hygiene", name), "utf8");
const SWIFT_TEST = "parentodo-ios/ParentodoTests/FooTests.swift";
const JS_TEST = "scripts/verify/foo.test.js";

test("TEST_LINE_SCAN: the SignOutCallSiteTests of 8756773e, which counts calls line by line over Sources, is caught", () => {
  const found = scan("parentodo-ios/ParentodoTests/SignOutCallSiteTests.swift", fixture("SignOutCallSiteTests-8756773e.swift.fixture"));
  assert.deepEqual(rules(found), ["TEST_LINE_SCAN:42"]);
});

test("TEST_LINE_SCAN: grepSwift of ForbiddenAPIsTests, which tests each split line, is caught", () => {
  assert.deepEqual(rules(scan(SWIFT_TEST, fixture("grepSwift-ForbiddenAPIsTests.swift.fixture"))), ["TEST_LINE_SCAN:13"]);
});

test("TEST_LINE_SCAN: a comment stripper that splits lines and joins them back is not a scan", () => {
  assert.deepEqual(scan(SWIFT_TEST, fixture("comment-strippers-8756773e.swift.fixture")), []);
});

test("TEST_LINE_SCAN: a Swift split with no source read, or no text test, is not flagged", () => {
  const onlyData = 'func f(_ text: String) -> Int {\n  text.split(separator: "\\n").filter { $0.contains("a") }.count\n}';
  assert.deepEqual(scan(SWIFT_TEST, onlyData), []);
  const noTest = 'for case let url as URL in e where url.pathExtension == "swift" {\n  let n = try String(contentsOf: url).components(separatedBy: "\\n").count\n  #expect(n > 0)\n}';
  assert.deepEqual(scan(SWIFT_TEST, noTest), []);
});

test("TEST_LINE_SCAN: the functions-test-deps.test.js line scan of functions sources is caught", () => {
  assert.deepEqual(rules(scan(JS_TEST, fixture("functions-test-deps-test-261.js.fixture"))), ["TEST_LINE_SCAN:10"]);
});

test("TEST_LINE_SCAN: a node test that reads a header of 10 lines or fewer, a temp file, a re-join or a bare count is not flagged", () => {
  for (const name of ["run-checks-header-read-396.js.fixture", "temp-file-lines.js.fixture", "comment-stripper-joined.js.fixture", "split-only-count.js.fixture"]) {
    assert.deepEqual(scan(JS_TEST, fixture(name)), [], name);
  }
});

test("TEST_LINE_SCAN: a second scan in a file whose baseline allows one is blocked with file:line and the fix", () => {
  const text = fixture("functions-test-deps-test-261.js.fixture") + fixture("functions-test-deps-test-261.js.fixture");
  const found = scan(JS_TEST, text);
  assert.equal(found.length, 2);
  const messages = lib.ratchet({ findings: found, scanned: [JS_TEST], rules: RULES, baseline: { TEST_LINE_SCAN: { [JS_TEST]: { count: 1, reason: "r" } } }, baselineName: "b.json", mode: "staged" });
  assert.equal(messages.length, 1);
  assert.match(messages[0], /^TEST_LINE_SCAN: .* at scripts\/verify\/foo\.test\.js:\d+, scripts\/verify\/foo\.test\.js:\d+\. This file has 2 but the baseline allows 1\. Fix: .*js-tokens\.js/);
});

// Pre-review attack A6 (2026-11-27): each of these idioms split a source file into lines and tested each line, and the
// rule saw none of them. One fixture per idiom, each the attacker's case.
const IDIOMS = {
  "for-of-split.js": "for (const line of src.split(...))",
  "for-of-inline-read.js": "for (const line of fs.readFileSync(...).split(...))",
  "crlf-regex-split.js": "split(/\\r?\\n|\\r/)",
  "os-eol-split.js": "split(os.EOL)",
  "destructured-root.js": "a path under a ROOT taken by destructuring from a relative require",
  "assigned-after-let.js": "let lines; lines = src.split(...)",
  "components-newlines.swift": ".components(separatedBy: .newlines)",
  "split-where-separator.swift": ".split(whereSeparator: \\.isNewline)",
  "split-max-splits.swift": ".split(separator:omittingEmptySubsequences:maxSplits:)",
  "enumerate-lines.swift": ".enumerateLines",
  "first-index-where.swift": "lines.firstIndex(where:)",
};
for (const [name, idiom] of Object.entries(IDIOMS)) {
  test("TEST_LINE_SCAN: a line scan written as " + idiom + " is caught", () => {
    const found = scan(name.endsWith(".swift") ? SWIFT_TEST : JS_TEST, fixture("line-scan-idioms/" + name + ".fixture"));
    assert.deepEqual(found.map((f) => f.rule), ["TEST_LINE_SCAN"]);
  });
}

test("TEST_LINE_SCAN: a file read from a folder that an imported function made, and a split on another separator, are not flagged", () => {
  assert.deepEqual(scan(JS_TEST, fixture("line-scan-idioms/called-import-temp-read.js.fixture")), []);
  const fields = 'let url = root.appendingPathComponent("Parentodo/Sources/App/A.swift")\nlet head = try String(contentsOf: url).split(separator: ",", maxSplits: 1)\n#expect(head.first!.contains("a"))';
  assert.deepEqual(scan(SWIFT_TEST, fields), []);
});
