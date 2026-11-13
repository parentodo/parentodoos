#!/usr/bin/env node
"use strict";

const assert = require("assert");
const {
  buildXcodebuildArgs,
  parseSimulatorValidationResult,
} = require("./validate-ios-simulator-results");

const passedResult = parseSimulatorValidationResult({
  exitCode: 0,
  stdout: `
Test Suite 'ParentodoTests.xctest' started.
Test Suite 'ParentodoTests.xctest' passed at 2026-05-31 10:00:00.000.
	 Executed 42 tests, with 0 failures (0 unexpected) in 1.234 (1.567) seconds
** TEST SUCCEEDED **
`,
  stderr: "",
  durationMs: 1567,
  command: "xcodebuild test ...",
});

assert.deepStrictEqual(passedResult, {
  status: "passed",
  passed: true,
  exitCode: 0,
  testsRun: 42,
  testsFailed: 0,
  failures: [],
  blockedReason: null,
  durationMs: 1567,
  command: "xcodebuild test ...",
});

const failedResult = parseSimulatorValidationResult({
  exitCode: 65,
  stdout: `
Test Case '-[ParentodoTests.ScheduleShiftServiceTests testRejectsInvalidOffset]' failed (0.001 seconds).
	 Executed 42 tests, with 1 failure (0 unexpected) in 1.234 (1.567) seconds
** TEST FAILED **
`,
  stderr: "",
  command: "xcodebuild test ...",
});

assert.strictEqual(failedResult.status, "failed");
assert.strictEqual(failedResult.passed, false);
assert.strictEqual(failedResult.testsRun, 42);
assert.strictEqual(failedResult.testsFailed, 1);
assert.deepStrictEqual(failedResult.failures, [
  "-[ParentodoTests.ScheduleShiftServiceTests testRejectsInvalidOffset]",
]);

const blockedResult = parseSimulatorValidationResult({
  exitCode: 70,
  stdout: "",
  stderr: "xcodebuild: error: Unable to find a destination matching the provided destination specifier",
  command: "xcodebuild test ...",
});

assert.strictEqual(blockedResult.status, "blocked");
assert.strictEqual(blockedResult.blockedReason, "requested iOS simulator destination is unavailable");

const args = buildXcodebuildArgs({
  resultBundlePath: "/tmp/Parentodo.xcresult",
  destination: "platform=iOS Simulator,name=iPhone 17 Pro",
});

assert.deepStrictEqual(args, [
  "test",
  "-project",
  "Parentodo.xcodeproj",
  "-scheme",
  "Parentodo",
  "-testPlan",
  "Parentodo",
  "-destination",
  "platform=iOS Simulator,name=iPhone 17 Pro",
  "-resultBundlePath",
  "/tmp/Parentodo.xcresult",
  "CODE_SIGNING_ALLOWED=NO",
]);

console.log("Validated iOS simulator validation result parsing and command construction.");
