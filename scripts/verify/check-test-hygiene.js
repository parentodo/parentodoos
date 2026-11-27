#!/usr/bin/env node
// W1-16. Test hygiene that makes tests flaky or empty:
//   TEST_NO_SLEEP      a test waits a fixed time (Task.sleep, Thread.sleep, usleep, setTimeout)
//   TEST_WALL_CLOCK    a test reads the real clock or calendar (Date(), Calendar.current, ...)
//   TEST_TAUTOLOGY     an assertion that cannot fail (XCTAssertTrue(true), #expect(true))
//   TEST_LINE_SCAN     a test splits a source file into lines and tests each line for text (scripts/verify/test-line-scan.js)
//
//   node scripts/verify/check-test-hygiene.js --staged | --all [--update-baseline]
//
// Existing hits are in test-hygiene-baseline.json (count and reason per file); a count may not grow
// and must be lowered when it shrinks.

const path = require("node:path");
const lib = require("./test-hygiene-lib.js");
const { lineScanHits } = require("./test-line-scan.js");

const BASELINE = path.join(__dirname, "test-hygiene-baseline.json");
const TOOL = "check-test-hygiene.js";

const RULES = {
  TEST_NO_SLEEP: {
    what: "a test waits a fixed amount of wall time",
    fix: "wait for the real event instead: await the async work itself, use a continuation or AsyncStream, or MockNotificationCenter.waitForQuiescence() for notification mocks.",
    tool: TOOL,
  },
  TEST_WALL_CLOCK: {
    what: "a test reads the real clock, calendar, or time zone, so it passes today and fails on another day or zone",
    fix: "pass a fixed date in and use a Calendar with an explicit time zone (Calendar(identifier: .gregorian) with timeZone set). In functions tests inject now as a parameter.",
    tool: TOOL,
  },
  TEST_TAUTOLOGY: {
    what: "an assertion that always passes, so the test proves nothing",
    fix: "assert the behavior the test name describes (call the code and check its result), or delete the test.",
    tool: TOOL,
  },
  TEST_LINE_SCAN: {
    what: "a test reads a source file, splits it into lines and tests each line for text, so a call split over two lines or two calls on one line are miscounted and the test can pass without judging the source",
    fix: "scan the whole text with a token or syntax scan: in Swift SwiftSourceScan(source).matches(of:) (parentodo-ios/ParentodoTests/SwiftSourceScan.swift); in node functions/tools/js-tokens.js (tokenize, stripComments) or a parser. A line split that only re-joins the lines, or reads a header of 10 lines or fewer, is not a scan.",
    tool: TOOL,
  },
};

const SWIFT_PATTERNS = {
  TEST_NO_SLEEP: [/\bTask\.sleep\s*\(/, /\bThread\.sleep\s*\(/, /\busleep\s*\(/, /(?:^|[^.\w])sleep\s*\(/],
  TEST_WALL_CLOCK: [
    /\bDate\s*\(\s*\)/,
    /\bDate\.now\b/,
    /\bCalendar\.(?:current|autoupdatingCurrent)\b/,
    /\bTimeZone\.(?:current|autoupdatingCurrent)\b/,
    /\bDate\s*\(\s*timeIntervalSinceNow/,
  ],
  TEST_TAUTOLOGY: [
    /\bXCTAssert(?:True)?\s*\(\s*true\s*[,)]/,
    /\bXCTAssertFalse\s*\(\s*false\s*[,)]/,
    /#expect\s*\(\s*true\s*[,)]/,
    /#expect\s*\(\s*(\d+)\s*==\s*\1\s*[,)]/,
    /\bXCTAssertEqual\s*\(\s*(\w+)\s*,\s*\1\s*[,)]/,
  ],
};

const JS_PATTERNS = {
  TEST_NO_SLEEP: [
    /^\s*(?:await\s+)?new\s+Promise\s*\(\s*\(?\s*\w+\s*\)?\s*=>\s*setTimeout\s*\(\s*\w+\s*,/,
    /^\s*await\s+(?:sleep|delay)\s*\(/,
  ],
  TEST_TAUTOLOGY: [
    /^\s*assert(?:\.ok)?\s*\(\s*true\s*[,)]/,
    /^\s*assert\.(?:equal|strictEqual)\s*\(\s*(\w+)\s*,\s*\1\s*[,)]/,
    /^\s*expect\s*\(\s*true\s*\)\.toBe\s*\(\s*true\s*\)/,
  ],
};
const JS_CLOCK_PATTERNS = [/\bnew\s+Date\s*\(\s*\)/, /\bDate\.now\s*\(\s*\)/];
const FUNCTIONS_TEST = /^functions\/test\//;

function apply(file, code, table) {
  const out = [];
  for (const [rule, patterns] of Object.entries(table)) {
    code.split("\n").forEach((l, i) => {
      if (patterns.some((re) => re.test(l))) out.push({ file, rule, line: i + 1 });
    });
  }
  return out;
}

function scan(file, text) {
  const code = lib.stripComments(text);
  const scanHits = lineScanHits(file, code);
  if (file.endsWith(".swift")) return [...apply(file, code, SWIFT_PATTERNS), ...scanHits];
  if (!file.endsWith(".js")) return [];
  const table = { ...JS_PATTERNS };
  if (FUNCTIONS_TEST.test(file)) table.TEST_WALL_CLOCK = JS_CLOCK_PATTERNS;
  return [...apply(file, code, table), ...scanHits];
}

module.exports = { scan, RULES, BASELINE };

if (require.main === module) {
  process.exitCode = lib.runCli({
    argv: process.argv.slice(2),
    scan,
    rules: RULES,
    baselineFile: BASELINE,
    baselineName: "scripts/verify/test-hygiene-baseline.json",
    check: "scripts/verify/checks.d/61-test-hygiene.sh",
  });
}
