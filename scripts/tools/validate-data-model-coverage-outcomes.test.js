#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  summarizeParsedCoverageOutcomes,
  validateCoverageOutcomes,
  validateCoverageOutcomesFromFile,
} = require("./validate-data-model-coverage-outcomes");

const fixture = `
# Data Model Implementation Gap Report

## No-Gap Coverage

### NG-01 Covered model

**Classification:** \`completed_no_gap\`.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#ng-01-covered-model\`

## Must-Implement Gaps

### MI-01 Missing behavior

**Classification:** \`must_implement\`.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#mi-01-missing-behavior\`

## Excluded From Current Branch

### EX-01 Backend lifecycle

**Classification:** \`excluded_from_current_branch\`.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#ex-01-backend-lifecycle\`

## Needs Review

### NR-01 Ownership semantics

**Classification:** \`needs_review\`. The intent affects destructive flows.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#nr-01-ownership-semantics\`

## Excluded and Needs-Review Worklist
`;

const valid = validateCoverageOutcomes(fixture);
assert.strictEqual(valid.coverageItems.length, 4);
assert.deepStrictEqual(valid.summary, {
  completed_no_gap: 1,
  must_implement: 1,
  excluded_from_current_branch: 1,
  needs_review: 1,
});
assert.deepStrictEqual(summarizeParsedCoverageOutcomes(valid.coverageItems), valid.summary);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace(
        "**Classification:** `must_implement`.",
        "**Classification:** `must_implement` and `needs_review`."
      )
    ),
  /MI-01 has duplicate coverage outcomes: must_implement, needs_review/
);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace("**Classification:** `completed_no_gap`.", "**Classification:** `unknown`.")
    ),
  /NG-01 has invalid coverage outcome\(s\): unknown/
);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace("**Classification:** `completed_no_gap`.\n", "")
    ),
  /NG-01 is missing a Classification coverage outcome/
);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace(
        "**Classification:** `needs_review`.",
        "**Classification:** `needs_review` and `unknown`."
      )
    ),
  /NR-01 has invalid coverage outcome\(s\): unknown/
);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace(
        "## Excluded and Needs-Review Worklist",
        `### NR-01 Duplicate ownership semantics

**Classification:** \`needs_review\`.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#nr-01-duplicate-ownership-semantics\`

## Excluded and Needs-Review Worklist`
      )
    ),
  /NR-01 appears in both Needs Review and Needs Review/
);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace("**Issue required:** yes.", "**Issue required:** no.")
    ),
  /EX-01 issueRequired is false, expected true/
);

assert.throws(
  () =>
    validateCoverageOutcomes(
      fixture.replace(
        "docs/data-model-implementation-gap-report.md#nr-01-ownership-semantics",
        "docs/data-model-implementation-gap-report.md#mi-01-missing-behavior"
      )
    ),
  /NR-01 and MI-01 share report link/
);

const reportPath = path.resolve(
  __dirname,
  "../..",
  "docs",
  "data-model-implementation-gap-report.md"
);

if (fs.existsSync(reportPath)) {
  const reportResult = validateCoverageOutcomesFromFile(reportPath);

  assert.deepStrictEqual(reportResult.summary, {
    completed_no_gap: 10,
    must_implement: 12,
    excluded_from_current_branch: 3,
    needs_review: 2,
  });
  assert.strictEqual(reportResult.coverageItems.length, 27);

  const parsedOutcomeIds = Object.fromEntries(
    Object.keys(reportResult.summary).map((classification) => [
      classification,
      reportResult.coverageItems
        .filter((item) => item.coverageOutcome.acceptable[0] === classification)
        .map((item) => item.worklistId),
    ])
  );

  assert.deepStrictEqual(parsedOutcomeIds, {
    completed_no_gap: [
      "NG-01",
      "NG-02",
      "NG-03",
      "NG-04",
      "NG-05",
      "NG-06",
      "NG-07",
      "NG-08",
      "NG-09",
      "NG-10",
    ],
    must_implement: [
      "MI-01",
      "MI-02",
      "MI-03",
      "MI-04",
      "MI-05",
      "MI-06",
      "MI-07",
      "MI-08",
      "MI-09",
      "MI-10",
      "MI-11",
      "MI-12",
    ],
    excluded_from_current_branch: ["EX-01", "EX-02", "EX-03"],
    needs_review: ["NR-01", "NR-02"],
  });
}

console.log(
  "Validated that every extracted data-model report item has exactly one acceptable coverage outcome."
);
