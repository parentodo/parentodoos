#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");

const DEFAULT_SIMULATOR_TARGET = "ios-simulator-validation";
const DEFAULT_FIREBASE_TARGET = "firebase-emulator-validation";
const REQUIRED_WAIVER_FIELDS = [
  "waiverId",
  "validationTarget",
  "status",
  "blockedReason",
  "blockedCommand",
  "blockedAt",
  "substituteEvidence",
  "requiredFollowUp",
];
const REQUIRED_EVIDENCE_FIELDS = ["evidenceType", "command", "status", "summary"];

function isNonEmptyString(value) {
  return typeof value === "string" && value.trim().length > 0;
}

function normalizeArtifactPaths(paths = []) {
  return [...new Set(paths.filter(isNonEmptyString))];
}

function createEnvironmentBlockedWaiver({
  waiverId,
  validationTarget,
  blockedReason,
  blockedCommand,
  blockedAt = new Date().toISOString(),
  substituteEvidence,
  requiredFollowUp,
  notes = [],
} = {}) {
  return {
    waiverId,
    validationTarget,
    status: "blocked",
    blockedReason,
    blockedCommand,
    blockedAt,
    substituteEvidence: (substituteEvidence || []).map((evidence) => ({
      evidenceType: evidence.evidenceType,
      command: evidence.command,
      status: evidence.status,
      summary: evidence.summary,
      artifactPaths: normalizeArtifactPaths(evidence.artifactPaths),
    })),
    requiredFollowUp,
    notes: notes.filter(isNonEmptyString),
  };
}

function createSimulatorValidationWaiver({
  simulatorResult,
  substituteEvidence,
  blockedAt,
  requiredFollowUp =
    "Run the iOS simulator validation command in an environment with CoreSimulatorService, writable Xcode caches, and resolved SwiftPM dependencies.",
  notes,
} = {}) {
  return createEnvironmentBlockedWaiver({
    waiverId: "phase-1-ios-simulator-validation-blocked",
    validationTarget: DEFAULT_SIMULATOR_TARGET,
    blockedReason: simulatorResult?.blockedReason,
    blockedCommand: simulatorResult?.command,
    blockedAt,
    substituteEvidence,
    requiredFollowUp,
    notes,
  });
}

function createFirebaseEmulatorValidationWaiver({
  firebaseResult,
  substituteEvidence,
  blockedAt,
  requiredFollowUp =
    "Run the Firebase emulator validation command in an environment where auth/firestore emulators can bind local ports.",
  notes,
} = {}) {
  return createEnvironmentBlockedWaiver({
    waiverId: "phase-1-firebase-emulator-validation-blocked",
    validationTarget: DEFAULT_FIREBASE_TARGET,
    blockedReason: firebaseResult?.blockedReason,
    blockedCommand: firebaseResult?.command,
    blockedAt,
    substituteEvidence,
    requiredFollowUp,
    notes,
  });
}

function validateEnvironmentBlockedWaiver(waiver = {}) {
  const errors = [];

  for (const field of REQUIRED_WAIVER_FIELDS) {
    const value = waiver[field];
    if (field === "substituteEvidence") {
      if (!Array.isArray(value) || value.length === 0) {
        errors.push("substituteEvidence must contain at least one evidence item.");
      }
    } else if (!isNonEmptyString(value)) {
      errors.push(`${field} is required.`);
    }
  }

  if (waiver.status && waiver.status !== "blocked") {
    errors.push("status must be blocked for an environment-blocked waiver.");
  }

  if (waiver.blockedAt && Number.isNaN(Date.parse(waiver.blockedAt))) {
    errors.push("blockedAt must be an ISO-parseable timestamp.");
  }

  for (const [index, evidence] of (waiver.substituteEvidence || []).entries()) {
    for (const field of REQUIRED_EVIDENCE_FIELDS) {
      if (!isNonEmptyString(evidence[field])) {
        errors.push(`substituteEvidence[${index}].${field} is required.`);
      }
    }

    if (evidence.status && evidence.status !== "passed") {
      errors.push(`substituteEvidence[${index}].status must be passed.`);
    }

    if (
      !Array.isArray(evidence.artifactPaths) ||
      evidence.artifactPaths.length === 0 ||
      evidence.artifactPaths.some((artifactPath) => !isNonEmptyString(artifactPath))
    ) {
      errors.push(`substituteEvidence[${index}].artifactPaths must contain at least one path.`);
    }
  }

  return errors;
}

function assertValidEnvironmentBlockedWaiver(waiver) {
  const errors = validateEnvironmentBlockedWaiver(waiver);
  if (errors.length > 0) {
    throw new Error(`Invalid environment-blocked waiver:\n- ${errors.join("\n- ")}`);
  }
  return waiver;
}

function recordEnvironmentBlockedWaiver({ waiver, outPath }) {
  assertValidEnvironmentBlockedWaiver(waiver);
  if (!isNonEmptyString(outPath)) {
    throw new Error("outPath is required to record an environment-blocked waiver.");
  }
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, `${JSON.stringify(waiver, null, 2)}\n`);
  return waiver;
}

function parseArgs(argv) {
  const options = {
    artifactPaths: [],
    validationTarget: DEFAULT_SIMULATOR_TARGET,
  };

  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--out") {
      options.outPath = path.resolve(argv[++index]);
    } else if (arg === "--validation-target") {
      options.validationTarget = argv[++index];
    } else if (arg === "--waiver-id") {
      options.waiverId = argv[++index];
    } else if (arg === "--required-follow-up") {
      options.requiredFollowUp = argv[++index];
    } else if (arg === "--blocked-reason") {
      options.blockedReason = argv[++index];
    } else if (arg === "--blocked-command") {
      options.blockedCommand = argv[++index];
    } else if (arg === "--evidence-type") {
      options.evidenceType = argv[++index];
    } else if (arg === "--evidence-command") {
      options.evidenceCommand = argv[++index];
    } else if (arg === "--evidence-summary") {
      options.evidenceSummary = argv[++index];
    } else if (arg === "--artifact-path") {
      options.artifactPaths.push(argv[++index]);
    } else if (arg === "--blocked-at") {
      options.blockedAt = argv[++index];
    } else if (arg === "-h" || arg === "--help") {
      options.help = true;
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }

  return options;
}

function printHelp() {
  console.log(
    [
      "Usage: node scripts/tools/record-environment-blocked-waiver.js --out PATH --validation-target TARGET --blocked-reason TEXT --blocked-command CMD --evidence-type TYPE --evidence-command CMD --evidence-summary TEXT --artifact-path PATH",
      "",
      "Records an environment-blocked validation blockage with substitute local evidence.",
    ].join("\n")
  );
}

function main(argv = process.argv.slice(2)) {
  const options = parseArgs(argv);
  if (options.help) {
    printHelp();
    return 0;
  }

  const waiver = createEnvironmentBlockedWaiver({
    waiverId:
      options.waiverId ||
      `phase-1-${options.validationTarget.replace(/[^a-z0-9]+/gi, "-").toLowerCase()}-blocked`,
    validationTarget: options.validationTarget,
    blockedReason: options.blockedReason,
    blockedCommand: options.blockedCommand,
    blockedAt: options.blockedAt,
    substituteEvidence: [
      {
        evidenceType: options.evidenceType,
        command: options.evidenceCommand,
        status: "passed",
        summary: options.evidenceSummary,
        artifactPaths: options.artifactPaths,
      },
    ],
    requiredFollowUp:
      options.requiredFollowUp ||
      `Run ${options.validationTarget} in an environment where the blocked command can execute.`,
  });

  recordEnvironmentBlockedWaiver({ waiver, outPath: options.outPath });
  console.log(`Recorded environment-blocked waiver at ${options.outPath}.`);
  return 0;
}

if (require.main === module) {
  try {
    process.exitCode = main();
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = {
  REQUIRED_EVIDENCE_FIELDS,
  REQUIRED_WAIVER_FIELDS,
  createEnvironmentBlockedWaiver,
  createFirebaseEmulatorValidationWaiver,
  createSimulatorValidationWaiver,
  recordEnvironmentBlockedWaiver,
  validateEnvironmentBlockedWaiver,
};
