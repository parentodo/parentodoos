#!/usr/bin/env node
// W1-13. Blocks tests that are switched off instead of fixed or deleted in the open:
// XCTSkip, @Test(.disabled), .enabled(if: false), #if false, JS test.skip / test.todo / .only,
// xctestplan skippedTests, commented-out tests, and tests with an empty body.
//
//   node scripts/verify/check-test-no-skip.js --staged | --all [--update-baseline]
//
// Existing hits are listed in test-skip-baseline.json (count and reason per file). A count may not
// grow, and it must be lowered when it shrinks.

const path = require("node:path");
const lib = require("./test-hygiene-lib.js");

const BASELINE = path.join(__dirname, "test-skip-baseline.json");
const TOOL = "check-test-no-skip.js";

const RULES = {
  TEST_NO_SKIP: {
    what: "a test is switched off, so it can never fail",
    fix: "run the test and fix it, or delete it in its own commit and say why in the message. Never skip, disable, or mark a test as todo.",
    tool: TOOL,
  },
  TEST_NO_COMMENTED_OUT: {
    what: "a test is commented out, so it can never fail",
    fix: "delete the commented-out test (git history keeps it) or turn it back on.",
    tool: TOOL,
  },
  TEST_NO_EMPTY_BODY: {
    what: "a test has an empty body, so it always passes",
    fix: "write the assertion the test name promises, or delete the test.",
    tool: TOOL,
  },
  TEST_ENABLED_IF: {
    what: "a Swift Testing suite or test runs only when a condition holds",
    fix: "run it on every build. If it truly needs an opt-in, add this file to scripts/verify/test-skip-baseline.json with the reason and ask an engineer to approve it.",
    tool: TOOL,
  },
};

const SWIFT_SKIP_LINE = [
  /\bXCTSkip(?:If|Unless)?\b/,
  /\bXCTExpectFailure\b/,
  /\bwithKnownIssue\b/,
  /^\s*#if\s+(?:false|0|NEVER|DISABLED|SKIP\w*)\s*$/,
];
const SWIFT_TRAIT_SKIP = /\.disabled\s*\(|\.enabled\s*\(\s*if:\s*(?:false|!\s*true|0\s*==\s*1)\b/;
const SWIFT_TRAIT_ENABLED_IF = /\.enabled\s*\(\s*if:/;
const SWIFT_COMMENTED = /^\s*(?:\/\/+|\/\*+)\s*(?:@Test\b|@Suite\b|func\s+test\w*\s*\()/;
const SWIFT_EMPTY = [
  /@Test\b[^{};]*?\bfunc\s+\w+\s*\([^)]*\)[^{};]*\{\s*\}/g,
  /\bfunc\s+test\w*\s*\([^)]*\)[^{};]*\{\s*\}/g,
];

const JS_SKIP_LINE = [
  /^\s*(?:await\s+)?(?:t\.)?(?:test|it|describe|suite)\.(?:skip|todo|only)\s*\(/,
  /^\s*(?:await\s+)?t\.(?:skip|todo)\s*\(/,
  /^\s*x(?:it|describe|test)\s*\(/,
  /^\s*(?:await\s+)?(?:t\.)?(?:test|it|describe|suite)\s*\(.*\b(?:skip|todo)\s*:\s*(?:true|["'\x60])/,
];
const JS_COMMENTED = /^\s*\/\/\s*(?:test|it|describe)\s*\(/;
const JS_EMPTY = /^\s*(?:test|it)\s*\(.*(?:async\s*)?\(\w*\)\s*=>\s*\{\s*\}\s*\)/;

function hits(rule, file, lines) {
  return lines.map((line) => ({ file, rule, line }));
}

function scanSwift(file, text) {
  const code = lib.stripComments(text);
  const out = [];
  const lines = code.split("\n");
  lines.forEach((l, i) => {
    if (SWIFT_SKIP_LINE.some((re) => re.test(l))) out.push({ file, rule: "TEST_NO_SKIP", line: i + 1 });
  });
  for (const attr of lib.swiftAttributes(code)) {
    if (SWIFT_TRAIT_SKIP.test(attr.text)) out.push({ file, rule: "TEST_NO_SKIP", line: attr.line });
    else if (SWIFT_TRAIT_ENABLED_IF.test(attr.text)) out.push({ file, rule: "TEST_ENABLED_IF", line: attr.line });
  }
  out.push(...hits("TEST_NO_COMMENTED_OUT", file, lib.matchLines(text, SWIFT_COMMENTED)));
  for (const re of SWIFT_EMPTY) {
    re.lastIndex = 0;
    let m;
    while ((m = re.exec(code))) out.push({ file, rule: "TEST_NO_EMPTY_BODY", line: lib.lineOf(code, m.index) });
  }
  return out;
}

function scanJs(file, text) {
  const code = lib.stripComments(text);
  const out = [];
  code.split("\n").forEach((l, i) => {
    if (JS_SKIP_LINE.some((re) => re.test(l))) out.push({ file, rule: "TEST_NO_SKIP", line: i + 1 });
  });
  out.push(...hits("TEST_NO_COMMENTED_OUT", file, lib.matchLines(text, JS_COMMENTED)));
  out.push(...hits("TEST_NO_EMPTY_BODY", file, lib.matchLines(code, JS_EMPTY)));
  return out;
}

function scan(file, text) {
  if (file.endsWith(".swift")) return scanSwift(file, text);
  if (file.endsWith(".xctestplan")) {
    return hits("TEST_NO_SKIP", file, lib.matchLines(text, /"skippedTests"|"selectedTests"/));
  }
  return scanJs(file, text);
}

module.exports = { scan, scanSwift, scanJs, RULES, BASELINE };

if (require.main === module) {
  process.exitCode = lib.runCli({
    argv: process.argv.slice(2),
    scan,
    rules: RULES,
    baselineFile: BASELINE,
    baselineName: "scripts/verify/test-skip-baseline.json",
    check: "scripts/verify/checks.d/60-test-no-skip.sh",
  });
}
