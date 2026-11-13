#!/usr/bin/env node
"use strict";

const assert = require("assert");
const {
  buildFirebaseEmulatorArgs,
  parseFirebaseEmulatorValidationResult,
} = require("./validate-firebase-emulator-results");

const passedResult = parseFirebaseEmulatorValidationResult({
  exitCode: 0,
  stdout: `
i  emulators: Starting emulators: auth, firestore
Firestore rules tests passed: 73
Script exited successfully (code 0)
`,
  stderr: "",
  durationMs: 4321,
  command:
    "firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 \"node scripts/verify/test-firestore-rules.js\"",
});

assert.deepStrictEqual(passedResult, {
  status: "passed",
  passed: true,
  exitCode: 0,
  assertionsPassed: 73,
  failures: [],
  blockedReason: null,
  durationMs: 4321,
  command:
    "firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 \"node scripts/verify/test-firestore-rules.js\"",
});

const failedResult = parseFirebaseEmulatorValidationResult({
  exitCode: 1,
  stdout: "FAIL: invalid status is rejected\n",
  stderr: "Error: invalid status is rejected: expected denied, got 200 {}",
  command:
    "firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 \"node scripts/verify/test-firestore-rules.js\"",
});

assert.strictEqual(failedResult.status, "failed");
assert.strictEqual(failedResult.passed, false);
assert.strictEqual(failedResult.blockedReason, null);
assert.deepStrictEqual(failedResult.failures, [
  "invalid status is rejected",
  "invalid status is rejected: expected denied, got 200 {}",
]);

const blockedResult = parseFirebaseEmulatorValidationResult({
  exitCode: 1,
  stdout: "",
  stderr: "listen EPERM on 127.0.0.1:8080 while starting the Firestore emulator",
  command:
    "firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 \"node scripts/verify/test-firestore-rules.js\"",
});

assert.strictEqual(blockedResult.status, "blocked");
assert.strictEqual(blockedResult.passed, false);
assert.strictEqual(blockedResult.blockedReason, "Firebase emulator port binding is unavailable");

const args = buildFirebaseEmulatorArgs({
  projectId: "parentodo-4e4c6",
  emulators: "auth,firestore",
  rulesTestScript: "scripts/verify/test-firestore-rules.js",
});

assert.deepStrictEqual(args, [
  "emulators:exec",
  "--only",
  "auth,firestore",
  "--project",
  "parentodo-4e4c6",
  "node scripts/verify/test-firestore-rules.js",
]);

console.log("Validated Firebase emulator validation result parsing and command construction.");
