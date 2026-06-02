#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  extractExcludedAndNeedsReviewItems,
  extractExcludedAndNeedsReviewItemsFromFile,
} = require("./extract-data-model-gap-worklist");

const fixture = `
# Data Model Implementation Gap Report

## Excluded From Current Branch

### EX-01 Backend cleanup

**Decision item:** Clean old records.
**Code state:** No backend implementation.
**Classification:** \`excluded_from_current_branch\`.
**Expected behavior:** Cleanup runs outside this branch.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#ex-01-backend-cleanup\`

### EX-02 Future export

**Decision item:** Export data.
**Classification:** \`excluded_from_current_branch\`.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#ex-02-future-export\`

## Needs Review

### NR-01 Admin deletion

**Decision item:** Confirm admin deletion behavior.
**Classification:** \`needs_review\`. The intent affects destructive ownership flows.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#nr-01-admin-deletion\`

## Excluded and Needs-Review Worklist

\`\`\`json
[
  {
    "worklistId": "EX-01",
    "decisionItem": "Backend cleanup",
    "classification": "excluded_from_current_branch",
    "issueRequired": true,
    "githubIssuePayload": {
      "title": "[data-model] Backend cleanup",
      "body": "Background...",
      "completionCondition": "Cleanup is tested."
    },
    "issueLink": null,
    "issueBlocker": "gh auth unavailable",
    "reportLink": "docs/data-model-implementation-gap-report.md#ex-01-backend-cleanup"
  },
  {
    "worklistId": "EX-02",
    "decisionItem": "Future export",
    "classification": "excluded_from_current_branch",
    "issueRequired": true,
    "githubIssuePayload": {
      "title": "[data-model] Future export",
      "body": "Background...",
      "completionCondition": "Export is tested."
    },
    "issueLink": null,
    "issueBlocker": "gh auth unavailable",
    "reportLink": "docs/data-model-implementation-gap-report.md#ex-02-future-export"
  },
  {
    "worklistId": "NR-01",
    "decisionItem": "Admin deletion",
    "classification": "needs_review",
    "issueRequired": true,
    "githubIssuePayload": {
      "title": "[data-model] Admin deletion",
      "body": "Background...",
      "completionCondition": "Decision is recorded."
    },
    "issueLink": null,
    "issueBlocker": "gh auth unavailable",
    "reportLink": "docs/data-model-implementation-gap-report.md#nr-01-admin-deletion"
  }
]
\`\`\`
`;

const extractedFixture = extractExcludedAndNeedsReviewItems(fixture);

assert.deepStrictEqual(
  extractedFixture.narrativeItems.map((item) => item.worklistId),
  ["EX-01", "EX-02", "NR-01"]
);
assert.deepStrictEqual(
  extractedFixture.excludedItems.map((item) => item.worklistId),
  ["EX-01", "EX-02"]
);
assert.deepStrictEqual(
  extractedFixture.needsReviewItems.map((item) => item.worklistId),
  ["NR-01"]
);
assert(
  extractedFixture.worklistItems.every(
    (item) =>
      item.issueRequired === true &&
      item.githubIssuePayload.title.startsWith("[data-model]") &&
      item.reportLink
  )
);

assert.throws(
  () =>
    extractExcludedAndNeedsReviewItems(
      fixture.replace('"worklistId": "NR-01"', '"worklistId": "NR-99"')
    ),
  /NR-01 is present in report narrative but missing from JSON worklist/
);

assert.throws(
  () =>
    extractExcludedAndNeedsReviewItems(
      fixture.replace('"classification": "needs_review"', '"classification": "must_implement"')
    ),
  /NR-01 JSON classification is must_implement, expected needs_review/
);

const reportPath = path.resolve(
  __dirname,
  "..",
  "docs",
  "data-model-implementation-gap-report.md"
);

if (fs.existsSync(reportPath)) {
  const extractedReport = extractExcludedAndNeedsReviewItemsFromFile(reportPath);

  assert.deepStrictEqual(
    extractedReport.excludedItems.map((item) => item.worklistId),
    ["EX-01", "EX-02", "EX-03"]
  );
  assert.deepStrictEqual(
    extractedReport.needsReviewItems.map((item) => item.worklistId),
    ["NR-01", "NR-02"]
  );
  assert.strictEqual(extractedReport.worklistItems.length, 5);
}

console.log(
  "Extracted all excluded and needs-review report items from narrative sections and the normalized JSON worklist, including mismatch detection."
);
