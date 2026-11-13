#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { parseSimulatorValidationResult } = require("./validate-ios-simulator-results");
const { parseFirebaseEmulatorValidationResult } = require("./validate-firebase-emulator-results");
const {
  REQUIRED_EVIDENCE_FIELDS,
  REQUIRED_WAIVER_FIELDS,
  createFirebaseEmulatorValidationWaiver,
  createEnvironmentBlockedWaiver,
  createSimulatorValidationWaiver,
  recordEnvironmentBlockedWaiver,
  validateEnvironmentBlockedWaiver,
} = require("./record-environment-blocked-waiver");

const simulatorBlockage = parseSimulatorValidationResult({
  exitCode: 70,
  stdout: "",
  stderr: "xcodebuild: error: Unable to find a destination matching the provided destination specifier",
  command:
    "cd parentodo-ios && xcodebuild test -project Parentodo.xcodeproj -scheme Parentodo -testPlan Parentodo -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO",
});

const waiver = createSimulatorValidationWaiver({
  simulatorResult: simulatorBlockage,
  blockedAt: "2026-05-31T18:00:00.000Z",
  substituteEvidence: [
    {
      evidenceType: "local-js-validator",
      command: "node scripts/tools/validate-ios-simulator-results.test.js",
      status: "passed",
      summary:
        "Runnable local parser test proves simulator blockage is classified as blocked without claiming simulator execution passed.",
      artifactPaths: [
        "scripts/tools/validate-ios-simulator-results.js",
        "scripts/tools/validate-ios-simulator-results.test.js",
      ],
    },
    {
      evidenceType: "report-contract-validator",
      command: "node scripts/verify/validate-data-model-gap-report.test.js",
      status: "passed",
      summary:
        "Runnable report validator preserves Phase 1 must_implement documentation while simulator validation remains environment-blocked.",
      artifactPaths: [
        "docs/data-model-implementation-gap-report.md",
        "scripts/verify/validate-data-model-gap-report.test.js",
      ],
    },
  ],
  notes: ["Firebase emulator execution is tracked as a separate blocked runtime-validation item."],
});

for (const field of REQUIRED_WAIVER_FIELDS) {
  assert(
    Object.prototype.hasOwnProperty.call(waiver, field),
    `waiver must include required field ${field}`
  );
}

assert.strictEqual(waiver.waiverId, "phase-1-ios-simulator-validation-blocked");
assert.strictEqual(waiver.validationTarget, "ios-simulator-validation");
assert.strictEqual(waiver.status, "blocked");
assert.strictEqual(
  waiver.blockedReason,
  "requested iOS simulator destination is unavailable"
);
assert(waiver.blockedCommand.includes("xcodebuild test"));
assert(waiver.requiredFollowUp.includes("Run the iOS simulator validation command"));
assert.strictEqual(waiver.substituteEvidence.length, 2);

for (const evidence of waiver.substituteEvidence) {
  for (const field of REQUIRED_EVIDENCE_FIELDS) {
    assert(
      Object.prototype.hasOwnProperty.call(evidence, field),
      `substitute evidence must include required field ${field}`
    );
  }
  assert.strictEqual(evidence.status, "passed");
  assert(evidence.artifactPaths.length > 0);
}

assert.deepStrictEqual(validateEnvironmentBlockedWaiver(waiver), []);

const firebaseBlockage = parseFirebaseEmulatorValidationResult({
  exitCode: 1,
  stdout: "",
  stderr: "Error: listen EPERM: operation not permitted 127.0.0.1:8080",
  command:
    'firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 "node scripts/verify/test-firestore-rules.js"',
});

const firebaseWaiver = createFirebaseEmulatorValidationWaiver({
  firebaseResult: firebaseBlockage,
  blockedAt: "2026-05-31T18:05:00.000Z",
  substituteEvidence: [
    {
      evidenceType: "local-js-validator",
      command: "node scripts/tools/validate-firebase-emulator-results.test.js",
      status: "passed",
      summary:
        "Runnable local parser test proves Firebase emulator port-binding failures are classified as blocked without claiming emulator execution passed.",
      artifactPaths: [
        "scripts/tools/validate-firebase-emulator-results.js",
        "scripts/tools/validate-firebase-emulator-results.test.js",
      ],
    },
  ],
});

assert.strictEqual(firebaseWaiver.waiverId, "phase-1-firebase-emulator-validation-blocked");
assert.strictEqual(firebaseWaiver.validationTarget, "firebase-emulator-validation");
assert.strictEqual(firebaseWaiver.blockedReason, "Firebase emulator port binding is unavailable");
assert(firebaseWaiver.blockedCommand.includes("firebase emulators:exec"));
assert.deepStrictEqual(validateEnvironmentBlockedWaiver(firebaseWaiver), []);

const genericWaiver = createEnvironmentBlockedWaiver({
  waiverId: "custom-validation-blocked",
  validationTarget: "custom-validation",
  blockedReason: "custom validation unavailable",
  blockedCommand: "custom validate",
  blockedAt: "2026-05-31T18:10:00.000Z",
  substituteEvidence: [
    {
      evidenceType: "unit-test",
      command: "node custom.test.js",
      status: "passed",
      summary: "Custom substitute evidence passed.",
      artifactPaths: ["custom.test.js"],
    },
  ],
  requiredFollowUp: "Run custom validate in a capable environment.",
});
assert.deepStrictEqual(validateEnvironmentBlockedWaiver(genericWaiver), []);


const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-waiver-"));
const outPath = path.join(tmpDir, "ios-simulator-waiver.json");
const firebaseOutPath = path.join(tmpDir, "firebase-emulator-waiver.json");
recordEnvironmentBlockedWaiver({ waiver, outPath });
recordEnvironmentBlockedWaiver({ waiver: firebaseWaiver, outPath: firebaseOutPath });

assert.deepStrictEqual(JSON.parse(fs.readFileSync(outPath, "utf8")), waiver);
assert.deepStrictEqual(JSON.parse(fs.readFileSync(firebaseOutPath, "utf8")), firebaseWaiver);

const missingEvidenceErrors = validateEnvironmentBlockedWaiver({
  ...waiver,
  substituteEvidence: [],
});

assert(
  missingEvidenceErrors.includes(
    "substituteEvidence must contain at least one evidence item."
  ),
  "waiver validation must reject missing substitute evidence"
);

const failedEvidenceErrors = validateEnvironmentBlockedWaiver({
  ...waiver,
  substituteEvidence: [
    {
      ...waiver.substituteEvidence[0],
      status: "failed",
    },
  ],
});

assert(
  failedEvidenceErrors.includes("substituteEvidence[0].status must be passed."),
  "substitute evidence must be passing evidence before it can justify a waiver"
);

console.log(
  "Validated environment-blocked iOS simulator and Firebase emulator waiver recording, required fields, and substitute evidence enforcement."
);
