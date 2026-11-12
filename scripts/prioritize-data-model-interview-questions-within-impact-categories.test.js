#!/usr/bin/env node
"use strict";

const assert = require("assert");
const {
  IMPACT_CATEGORIES,
  groupQuestionsByImpactCategory,
} = require("./group-data-model-must-implement-gaps-by-impact");
const {
  prioritizeInterviewQuestionsWithinImpactCategories,
  prioritizeInterviewQuestionsWithinImpactCategory,
} = require("./prioritize-data-model-interview-questions-within-impact-categories");

const shuffledGroups = [
  {
    categoryId: "data-integrity-loss",
    title: "Data Integrity and Data Loss Protection",
    gaps: [
      { linkedGapId: "MI-07", question: "actor metadata source?" },
      { linkedGapId: "MI-06", question: "activity write boundary?" },
      { linkedGapId: "MI-05", question: "transaction boundary?" },
      { linkedGapId: "MI-08", question: "delete lifecycle?" },
    ],
  },
  {
    categoryId: "blocking-functionality",
    title: "Blocking Functionality",
    gaps: [{ linkedGapId: "MI-03", question: "hard-block user flow?" }],
  },
  {
    categoryId: "scheduling",
    title: "Scheduling Correctness",
    gaps: [
      { linkedGapId: "MI-09", question: "guide creation cutoff?" },
      { linkedGapId: "MI-04", question: "overdue query owner?" },
      { linkedGapId: "MI-02", question: "DateComponents UI?" },
    ],
  },
];

const prioritizedGroups = prioritizeInterviewQuestionsWithinImpactCategories(
  shuffledGroups,
  IMPACT_CATEGORIES
);

assert.deepStrictEqual(
  prioritizedGroups.map((group) => ({
    categoryId: group.categoryId,
    gapIds: group.gaps.map((gap) => gap.linkedGapId),
  })),
  [
    {
      categoryId: "data-integrity-loss",
      gapIds: ["MI-08", "MI-05", "MI-06", "MI-07"],
    },
    {
      categoryId: "blocking-functionality",
      gapIds: ["MI-03"],
    },
    {
      categoryId: "scheduling",
      gapIds: ["MI-02", "MI-04", "MI-09"],
    },
  ],
  "Question prioritization must restore the configured order within each impact category."
);

assert.deepStrictEqual(
  shuffledGroups[0].gaps.map((gap) => gap.linkedGapId),
  ["MI-07", "MI-06", "MI-05", "MI-08"],
  "Question prioritization must not mutate the caller's group arrays."
);

assert.deepStrictEqual(
  prioritizeInterviewQuestionsWithinImpactCategory(
    [
      { worklistId: "MI-06", question: "activity write boundary?" },
      { worklistId: "MI-05", question: "transaction boundary?" },
    ],
    ["MI-05", "MI-06"]
  ).map((gap) => gap.worklistId),
  ["MI-05", "MI-06"],
  "Single-category prioritization must also accept raw worklistId gap records."
);

assert.throws(
  () =>
    prioritizeInterviewQuestionsWithinImpactCategory(
      [{ linkedGapId: "MI-99", question: "unknown?" }],
      ["MI-05", "MI-06"]
    ),
  /MI-99 is missing a category priority order/
);

const reversedInputs = [
  "MI-12",
  "MI-11",
  "MI-10",
  "MI-09",
  "MI-08",
  "MI-07",
  "MI-06",
  "MI-05",
  "MI-04",
  "MI-03",
  "MI-02",
  "MI-01",
].map((worklistId) => ({
  worklistId,
  decisionItem: `${worklistId} fixture decision`,
  classification: "must_implement",
  priorityBasis: "impact basis.",
  expectedBehavior: `${worklistId} expected behavior.`,
  completionValidation: `${worklistId} validation.`,
  reportLink: `docs/data-model-implementation-gap-report.md#${worklistId.toLowerCase()}`,
}));

const groupedQuestions = groupQuestionsByImpactCategory(reversedInputs);

assert.deepStrictEqual(
  groupedQuestions.map((group) => ({
    categoryId: group.categoryId,
    gapIds: group.gaps.map((gap) => gap.linkedGapId),
  })),
  IMPACT_CATEGORIES.map((category) => ({
    categoryId: category.categoryId,
    gapIds: category.gapIds,
  })),
  "Impact grouping must preserve each category's interview-question priority order even when inputs arrive reversed."
);

console.log(
  "Prioritized data-model interview questions within each impact category in the configured order."
);
