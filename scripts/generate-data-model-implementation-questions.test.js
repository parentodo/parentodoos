#!/usr/bin/env node
"use strict";

const assert = require("assert");
const path = require("path");
const {
  FALLBACK_IMPACT_TIERS,
  IMPACT_PRIORITY_WORKLIST_ORDER,
  QUESTION_PROMPTS_BY_WORKLIST_ID,
  fallbackImpactTier,
  generateImplementationQuestions,
  generateImplementationQuestionsFromFile,
  isBlockingFunctionalityGap,
  isDataIntegrityOrDataLossRisk,
  isDeveloperExperienceOrTestStabilityGap,
} = require("./generate-data-model-implementation-questions");

const fixtureInputs = [
  {
    worklistId: "MI-01",
    decisionItem: "Remove legacy Todo model fields from read/runtime surfaces",
    classification: "must_implement",
    priorityBasis: "high user/data-contract impact.",
    expectedBehavior: "Runtime Todo surfaces use subject and status only.",
    completionValidation: "Pass when legacy runtime reads are gone.",
    reportLink:
      "docs/data-model-implementation-gap-report.md#mi-01-remove-legacy-todo-model-fields-from-readruntime-surfaces",
  },
  {
    worklistId: "MI-99",
    decisionItem: "Fallback medium gap",
    classification: "must_implement",
    priorityBasis: "medium impact.",
    expectedBehavior: "Fallback behavior is implemented.",
    completionValidation: "Pass when fallback tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-99-fallback-gap",
  },
  {
    worklistId: "MI-03",
    decisionItem: "Enforce min-interval hard-block behavior",
    classification: "must_implement",
    priorityBasis: "high safety impact.",
    expectedBehavior: "Unsafe schedule shifts are blocked.",
    completionValidation: "Pass when interval violation tests pass.",
    reportLink:
      "docs/data-model-implementation-gap-report.md#mi-03-enforce-minintervalfromprevious-hard-block-behavior",
  },
  {
    worklistId: "MI-98",
    decisionItem: "Fallback high gap",
    classification: "must_implement",
    priorityBasis: "high impact.",
    expectedBehavior: "High-priority fallback behavior is implemented.",
    completionValidation: "Pass when fallback high tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-98-fallback-high-gap",
  },
];

const fixtureQuestions = generateImplementationQuestions(fixtureInputs);

assert.deepStrictEqual(
  fixtureQuestions.map((question) => question.linkedGapId),
  ["MI-03", "MI-01", "MI-98", "MI-99"],
  "Generated questions must be ordered by specified impact priority before fallback impact tiers."
);
assert.strictEqual(
  fixtureQuestions[1].question,
  QUESTION_PROMPTS_BY_WORKLIST_ID["MI-01"],
  "Known MI gaps must use the targeted implementation interview question."
);
assert.match(
  fixtureQuestions[2].question,
  /MI-98/,
  "Unknown high-impact gaps must receive fallback questions before lower-impact fallback gaps."
);
assert.match(
  fixtureQuestions[3].question,
  /MI-99/,
  "Unknown MI gaps must still receive a fallback question linked to the gap id."
);

const dataRiskQuestions = generateImplementationQuestions([
  {
    worklistId: "MI-95",
    decisionItem: "Fallback high safety gap",
    classification: "must_implement",
    priorityBasis: "high safety impact.",
    expectedBehavior: "Safety fallback behavior is implemented.",
    completionValidation: "Pass when safety tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-95-safety",
  },
  {
    worklistId: "MI-96",
    decisionItem: "Fallback data integrity gap",
    classification: "must_implement",
    priorityBasis: "medium data integrity risk.",
    expectedBehavior: "Data integrity is preserved.",
    completionValidation: "Pass when integrity tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-96-data-integrity",
  },
  {
    worklistId: "MI-97",
    decisionItem: "Fallback data-loss prevention gap",
    classification: "must_implement",
    priorityBasis: "medium data-loss prevention risk.",
    expectedBehavior: "Data loss is prevented.",
    completionValidation: "Pass when data-loss tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-97-data-loss",
  },
]);

assert.deepStrictEqual(
  dataRiskQuestions.map((question) => question.linkedGapId),
  ["MI-96", "MI-97", "MI-95"],
  "Fallback data integrity and data-loss risk gaps must map to the highest impact tier before other high-impact fallback gaps."
);
assert.strictEqual(
  isDataIntegrityOrDataLossRisk({
    priorityBasis: "medium data loss risk.",
  }),
  true,
  "Data loss risk text must be detected as highest-impact data risk."
);
assert.strictEqual(
  fallbackImpactTier({ priorityBasis: "medium data integrity risk." }),
  FALLBACK_IMPACT_TIERS.DATA_INTEGRITY_OR_LOSS,
  "Data integrity risk must use the highest fallback impact tier."
);

const impactTierQuestions = generateImplementationQuestions([
  {
    worklistId: "MI-90",
    decisionItem: "Fallback high-impact gap",
    classification: "must_implement",
    priorityBasis: "high workflow impact.",
    expectedBehavior: "High-impact workflow behavior is implemented.",
    completionValidation: "Pass when high-impact workflow tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-90-high",
  },
  {
    worklistId: "MI-94",
    decisionItem: "Fallback developer experience gap",
    classification: "must_implement",
    priorityBasis: "high developer experience and test stability impact.",
    expectedBehavior: "Developer workflow and tests stay stable.",
    completionValidation: "Pass when developer-experience tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-94-devex",
  },
  {
    worklistId: "MI-93",
    decisionItem: "Fallback blocking functionality gap",
    classification: "must_implement",
    priorityBasis: "medium blocking functionality impact.",
    missingEvidence: "The missing behavior blocks core functionality.",
    expectedBehavior: "The core flow is no longer blocked.",
    completionValidation: "Pass when blocking functionality tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-93-blocking-functionality",
  },
  {
    worklistId: "MI-91",
    decisionItem: "Fallback low-priority gap",
    classification: "must_implement",
    priorityBasis: "low impact.",
    expectedBehavior: "Low-priority fallback behavior is implemented.",
    completionValidation: "Pass when low-priority tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-91-low",
  },
  {
    worklistId: "MI-92",
    decisionItem: "Fallback data-loss gap",
    classification: "must_implement",
    priorityBasis: "medium data-loss prevention impact.",
    expectedBehavior: "Data loss is prevented.",
    completionValidation: "Pass when data-loss tests pass.",
    reportLink: "docs/data-model-implementation-gap-report.md#mi-92-data-loss",
  },
]);

assert.deepStrictEqual(
  impactTierQuestions.map((question) => question.linkedGapId),
  ["MI-92", "MI-93", "MI-90", "MI-94", "MI-91"],
  "Fallback developer-experience/test-stability questions must appear after higher-impact data-risk, blocking-functionality, and high-impact gaps."
);
assert(
  impactTierQuestions.findIndex((question) => question.linkedGapId === "MI-94") >
    impactTierQuestions.findIndex((question) => question.linkedGapId === "MI-90"),
  "Fallback developer-experience/test-stability questions must sort after higher-impact categories even when described as high developer experience impact."
);
assert.strictEqual(
  fallbackImpactTier({ priorityBasis: "medium blocking functionality impact." }),
  FALLBACK_IMPACT_TIERS.BLOCKING_FUNCTIONALITY,
  "Blocking functionality gaps must use the second fallback impact tier."
);
assert.strictEqual(
  fallbackImpactTier({ priorityBasis: "high developer experience and test stability impact." }),
  FALLBACK_IMPACT_TIERS.LOW,
  "Developer-experience/test-stability gaps must map to the lowest known impact tier."
);
assert.strictEqual(
  FALLBACK_IMPACT_TIERS.DEVELOPER_EXPERIENCE_OR_TEST_STABILITY,
  FALLBACK_IMPACT_TIERS.LOW,
  "The developer-experience/test-stability category must use the same priority value as low-impact gaps."
);
assert.strictEqual(
  fallbackImpactTier({ priorityBasis: "high test stability impact." }),
  FALLBACK_IMPACT_TIERS.LOW,
  "Test-stability gaps must map to the lowest known impact tier."
);
assert.strictEqual(
  isBlockingFunctionalityGap({
    missingEvidence: "This blocks user-facing functionality.",
  }),
  true,
  "Blocking functionality wording must be detected for fallback priority mapping."
);
assert.strictEqual(
  isDeveloperExperienceOrTestStabilityGap({
    priorityBasis: "high test stability impact.",
  }),
  true,
  "Test stability wording must be detected for fallback priority mapping."
);
assert.throws(
  () => generateImplementationQuestions(null),
  /questionInputs must be an array/
);
assert.throws(
  () =>
    generateImplementationQuestions([
      {
        worklistId: "EX-01",
        decisionItem: "Excluded gap",
        classification: "excluded_from_current_branch",
        priorityBasis: "deferred.",
        reportLink: "docs/data-model-implementation-gap-report.md#ex-01",
      },
    ]),
  /must be classified as must_implement/,
  "Question generation must reject excluded and needs-review gaps."
);

const reportPath = path.resolve(
  __dirname,
  "..",
  "docs",
  "data-model-implementation-gap-report.md"
);
const liveQuestions = generateImplementationQuestionsFromFile(reportPath);

assert.deepStrictEqual(
  liveQuestions.map((question) => question.linkedGapId),
  IMPACT_PRIORITY_WORKLIST_ORDER,
  "Live report must generate must-implement questions in the specified impact-priority order."
);

assert.deepStrictEqual(
  liveQuestions.slice(0, 4).map((question) => question.linkedGapId),
  ["MI-08", "MI-05", "MI-06", "MI-07"],
  "Live data-loss and data-integrity gaps must occupy the highest implementation interview priority slots."
);

for (const question of liveQuestions) {
  assert.strictEqual(
    question.questionId,
    `${question.linkedGapId}-Q1`,
    `${question.linkedGapId} question id must include the linked gap id.`
  );
  assert.strictEqual(
    question.question,
    QUESTION_PROMPTS_BY_WORKLIST_ID[question.linkedGapId],
    `${question.linkedGapId} must use its targeted remaining implementation question.`
  );
  assert(
    question.reportLink.includes(
      question.linkedGapId.toLowerCase()
    ),
    `${question.linkedGapId} report link must point back to the same gap anchor.`
  );
  assert(
    question.priorityBasis && question.completionValidation,
    `${question.linkedGapId} must preserve priority and validation context.`
  );
}

console.log(
  "Generated linked implementation interview questions for every selected must-implement data-model gap."
);
