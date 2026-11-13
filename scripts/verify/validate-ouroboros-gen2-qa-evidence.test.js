#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { validateEnvironmentBlockedWaiver } = require("../tools/record-environment-blocked-waiver");

const repoRoot = path.resolve(__dirname, "../..");
const reportPath = path.join(repoRoot, "docs", "data-model-implementation-gap-report.md");
const validatorPath = path.join(repoRoot, "scripts", "verify", "validate-data-model-gap-report.test.js");
const report = fs.readFileSync(reportPath, "utf8");
const validator = fs.readFileSync(validatorPath, "utf8");

const mustImplementSection = report.match(
  /## Must-Implement Gaps\n\n(?<body>[\s\S]*?)\n## Excluded From Current Branch/
);
assert(mustImplementSection, "Report must include Must-Implement Gaps section.");

const miHeadingMatches = [
  ...mustImplementSection.groups.body.matchAll(/^### (MI-\d{2})\b/gm),
];
assert.deepStrictEqual(
  miHeadingMatches.map((match) => match[1]),
  Array.from({ length: 12 }, (_, index) => `MI-${String(index + 1).padStart(2, "0")}`),
  "Report must render exactly MI-01 through MI-12 in order."
);

const phaseStatusLabels = [
  ...mustImplementSection.groups.body.matchAll(/^\*\*Phase 1 implementation status:\*\*/gm),
];
assert.strictEqual(
  phaseStatusLabels.length,
  12,
  "Report must render exactly 12 Phase 1 implementation status labels."
);

const mi07 = mustImplementSection.groups.body.match(
  /^### MI-07\b[\s\S]*?(?=^### MI-08\b)/m
);
assert(mi07, "MI-07 block must exist in report.");
const mi07Body = mi07[0];
const codeIndex = mi07Body.indexOf("**Code state:**");
const statusIndex = mi07Body.indexOf("**Phase 1 implementation status:**");
const missingIndex = mi07Body.indexOf("**Missing evidence:**");
assert(codeIndex >= 0, "MI-07 must contain Code state.");
assert(statusIndex >= 0, "MI-07 must contain Phase 1 implementation status.");
assert(missingIndex >= 0, "MI-07 must contain Missing evidence.");
assert(
  codeIndex < statusIndex && statusIndex < missingIndex,
  "MI-07 field order must be Code state, Phase 1 implementation status, then Missing evidence."
);
assert(
  /updated_by/.test(mi07Body) && /completed_by/.test(mi07Body),
  "MI-07 evidence must mention updated_by and completed_by."
);

assert(
  validator.includes("phaseOneStatusLabelMatches.length") &&
    validator.includes("is missing Phase 1 implementation status") &&
    validator.includes("Phase 1 implementation status must be distinct from Code state") &&
    validator.includes("Phase 1 implementation status must be a separate field"),
  "Report validator must enforce missing/separate/distinct Phase 1 implementation status fields."
);

for (const relativePath of [
  ".ouroboros/validation-waivers/ios-simulator-waiver.json",
  ".ouroboros/validation-waivers/firebase-emulator-waiver.json",
]) {
  const waiverPath = path.join(repoRoot, relativePath);
  assert(fs.existsSync(waiverPath), `${relativePath} must exist.`);
  const waiver = JSON.parse(fs.readFileSync(waiverPath, "utf8"));
  assert.deepStrictEqual(
    validateEnvironmentBlockedWaiver(waiver),
    [],
    `${relativePath} must be a valid environment-blocked waiver.`
  );
  assert.strictEqual(waiver.status, "blocked", `${relativePath} must record blocked status.`);
  assert(
    waiver.substituteEvidence.some((evidence) => evidence.status === "passed"),
    `${relativePath} must include passing substitute evidence.`
  );
}

assert(
  report.includes(".ouroboros/validation-waivers/ios-simulator-waiver.json") &&
    report.includes(".ouroboros/validation-waivers/firebase-emulator-waiver.json"),
  "Report must link both runtime validation waiver artifacts."
);

console.log(
  "Validated Ouroboros Gen 2 QA evidence: MI-07 fields, 12 MI/status labels, validator enforcement, and runtime validation waivers."
);
