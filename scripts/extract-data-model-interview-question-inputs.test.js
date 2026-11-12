#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  extractMustImplementQuestionInputsFromFile,
  selectMustImplementQuestionInputs,
} = require("./extract-data-model-interview-question-inputs");

const mixedGapItems = [
  {
    worklistId: "MI-01",
    decisionItem: "Remove legacy Todo fields",
    classification: "must_implement",
    priorityBasis: "high user/data-contract impact",
    missingEvidence: "Runtime still exposes legacy fields.",
    expectedBehavior: "Runtime Todo surfaces use Phase 1 concepts only.",
    implementationScope: "Todo repositories, projections, view models, tests.",
    completionValidation: "Pass when legacy reads are gone and tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-01-remove-legacy-todo-fields",
  },
  {
    worklistId: "EX-01",
    decisionItem: "Cloud Functions lifecycle cleanup",
    classification: "excluded_from_current_branch",
  },
  {
    worklistId: "NR-01",
    decisionItem: "Destructive family deletion behavior",
    classification: "needs_review",
  },
  {
    worklistId: "MI-02",
    decisionItem: "DateComponents-native shifts",
    expectedOutcome: {
      classification: "must_implement",
    },
    body: `
**Missing evidence:** The shift engine remains day-only.
**Expected behavior:** Shifts accept DateComponents.
**Implementation scope:** ScheduleShiftService, FamilyDataStore, tests.
**Completion validation:** Pass when DateComponents test cases pass.
**Priority basis:** high scheduling correctness impact.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#mi-02-datecomponents-native-shifts\`
`,
  },
  {
    worklistId: "NR-02",
    decisionItem: "Sort order review",
    coverageOutcome: {
      acceptable: ["needs_review"],
    },
  },
];

const selectedInputs = selectMustImplementQuestionInputs(mixedGapItems);

assert.deepStrictEqual(
  selectedInputs.map((item) => item.worklistId),
  ["MI-01", "MI-02"],
  "Question-generation inputs must include only must-implement gaps."
);

assert(
  selectedInputs.every((item) => item.classification === "must_implement"),
  "Every selected question-generation input must preserve must_implement classification."
);
assert(
  selectedInputs.every((item) => !item.worklistId.startsWith("EX") && !item.worklistId.startsWith("NR")),
  "Excluded and needs-review gaps must not be selected for implementation interview input."
);
assert.strictEqual(
  selectedInputs.find((item) => item.worklistId === "MI-02").priorityBasis,
  "high scheduling correctness impact."
);

assert.throws(
  () => selectMustImplementQuestionInputs(null),
  /gapItems must be an array/
);

const reportPath = path.resolve(
  __dirname,
  "..",
  "docs",
  "data-model-implementation-gap-report.md"
);

if (fs.existsSync(reportPath)) {
  const reportInputs = extractMustImplementQuestionInputsFromFile(reportPath);

  assert.strictEqual(
    reportInputs.length,
    12,
    "Live report must produce one question-generation input for each must-implement gap."
  );
  assert.deepStrictEqual(
    reportInputs.map((item) => item.worklistId),
    [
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
    ]
  );
  assert(
    reportInputs.every(
      (item) =>
        item.priorityBasis &&
        item.missingEvidence &&
        item.expectedBehavior &&
        item.implementationScope &&
        item.completionValidation &&
        item.reportLink
    ),
    "Live report question-generation inputs must carry the fields needed to generate implementation interview questions."
  );
}

console.log(
  "Selected only must-implement data-model gaps for implementation interview question-generation input."
);
