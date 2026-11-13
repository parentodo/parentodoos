#!/usr/bin/env node
"use strict";

const assert = require("assert");
const path = require("path");
const {
  extractMustImplementGapsFromFile,
} = require("./extract-data-model-must-implement-gaps");

const reportPath = path.resolve(
  __dirname,
  "../..",
  "docs",
  "data-model-implementation-gap-report.md"
);

const expectedGapIds = [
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
];

const expectedActionableTerms = new Map([
  [
    "MI-01",
    ["assignedMemberId", "guideItemId", "userDeltaDays", "firebase emulators:exec"],
  ],
  [
    "MI-02",
    [
      "xcodegen generate",
      "ScheduleShiftServiceTests",
      "ScheduleShiftChainInvariantTests",
      "ScheduleShiftSoloInvariantTests",
      "DataModelPolicyTests",
      "DateComponents",
      "Calendar(identifier: .gregorian)",
      "nanosecond",
    ],
  ],
  [
    "MI-03",
    [
      "schedule interval validator tests",
      "same-subscription rule order",
      "custom Todo exclusion",
      "suggested minimum date",
      "done-to-pending revert confirmation",
    ],
  ],
  [
    "MI-04",
    [
      "overdue repository query tests",
      "status == pending",
      "window_end < today",
      "terminal",
      "deleted",
    ],
  ],
  [
    "MI-05",
    [
      "chain-shift transaction tests",
      "runTransaction",
      "latest snapshot",
      "todoChainShift",
      "retry exhaustion",
    ],
  ],
  [
    "MI-06",
    ["TodoActivity", "TodoSnapshot", "append-only", "update/delete"],
  ],
  [
    "MI-07",
    ["updated_by", "completed_by", "done-to-pending", "snapshot"],
  ],
  [
    "MI-08",
    ["deleted_at", "pending_purge_at", "permanent-delete", "archived-member"],
  ],
  [
    "MI-09",
    ["today/calendar provider", "window_end", "subscription metadata", "created Todo counts"],
  ],
  [
    "MI-10",
    ["approved version payload", "scheduleRule", "guideVersion", "sortOrder"],
  ],
  [
    "MI-11",
    ["firestore.indexes.json", "created_at", "createdAt", "todo_id"],
  ],
  [
    "MI-12",
    ["subject picker", "Extended Member", "subject_kind", "subject reference"],
  ],
]);

assert.deepStrictEqual(
  [...expectedActionableTerms.keys()],
  expectedGapIds,
  "Completion-validation expectations must cover every must-implement gap."
);

const mustImplementGaps = extractMustImplementGapsFromFile(reportPath);

assert.deepStrictEqual(
  mustImplementGaps.map((item) => item.worklistId),
  expectedGapIds,
  "Report must expose exactly MI-01 through MI-12 as must-implement gaps."
);

const failures = mustImplementGaps.flatMap((gap) => {
  const completionValidation = gap.completionValidation || "";
  const requiredActionableTerms = expectedActionableTerms.get(gap.worklistId) || [];
  const gapFailures = [];

  if (gap.classification !== "must_implement") {
    gapFailures.push(`${gap.worklistId} must be classified as must_implement.`);
  }

  if (!completionValidation) {
    gapFailures.push(`${gap.worklistId} must include a Completion validation field.`);
    return gapFailures;
  }

  if (completionValidation.length < 180) {
    gapFailures.push(
      `${gap.worklistId} Completion validation must be detailed enough to be actionable.`
    );
  }

  if (!completionValidation.includes("Pass when")) {
    gapFailures.push(
      `${gap.worklistId} Completion validation must include an explicit pass condition.`
    );
  }

  if (!/\b(Run|run)\b/.test(completionValidation)) {
    gapFailures.push(
      `${gap.worklistId} Completion validation must name runnable validation.`
    );
  }

  const missingTerms = requiredActionableTerms.filter(
    (term) => !completionValidation.includes(term)
  );
  for (const term of missingTerms) {
    gapFailures.push(
      `${gap.worklistId} Completion validation is missing actionable term: ${term}.`
    );
  }

  return gapFailures;
});

assert.deepStrictEqual(
  failures,
  [],
  `Invalid must-implement Completion validation fields:\n- ${failures.join("\n- ")}`
);

console.log(
  `Validated actionable Completion validation for ${mustImplementGaps.length} must-implement data-model gaps.`
);
