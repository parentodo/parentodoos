#!/usr/bin/env node
"use strict";

const {
  generateImplementationQuestions,
  generateImplementationQuestionsFromFile,
} = require("./generate-data-model-implementation-questions");
const {
  prioritizeInterviewQuestionsWithinImpactCategories,
} = require("./prioritize-data-model-interview-questions-within-impact-categories");

const IMPACT_CATEGORIES = [
  {
    categoryId: "data-integrity-loss",
    title: "Data Integrity and Data Loss Protection",
    gapIds: ["MI-08", "MI-05", "MI-06", "MI-07"],
  },
  {
    categoryId: "blocking-functionality",
    title: "Blocking Functionality",
    gapIds: ["MI-03"],
  },
  {
    categoryId: "scheduling",
    title: "Scheduling Correctness",
    gapIds: ["MI-02", "MI-04", "MI-09"],
  },
  {
    categoryId: "data-contract",
    title: "Data Contract Cleanup",
    gapIds: ["MI-01"],
  },
  {
    categoryId: "guide-evolution",
    title: "Guide Evolution",
    gapIds: ["MI-10"],
  },
  {
    categoryId: "subject-model",
    title: "Subject Model Completeness",
    gapIds: ["MI-12"],
  },
  {
    categoryId: "developer-experience-test-stability",
    title: "Developer Experience and Test Stability",
    gapIds: ["MI-11"],
  },
];

const CATEGORY_BY_GAP_ID = new Map(
  IMPACT_CATEGORIES.flatMap((category) =>
    category.gapIds.map((gapId) => [gapId, category])
  )
);

function getGapId(gap) {
  return gap?.worklistId || gap?.linkedGapId;
}

function groupMustImplementGapsByImpactCategory(gaps) {
  if (!Array.isArray(gaps)) {
    throw new TypeError("gaps must be an array.");
  }

  const groups = IMPACT_CATEGORIES.map((category) => ({
    categoryId: category.categoryId,
    title: category.title,
    gaps: [],
  }));
  const groupById = new Map(groups.map((group) => [group.categoryId, group]));
  const seenGapIds = new Set();

  for (const gap of gaps) {
    const gapId = getGapId(gap);
    const category = CATEGORY_BY_GAP_ID.get(gapId);
    if (!category) {
      throw new Error(`${gapId || "unknown gap"} is missing an impact category.`);
    }

    if (seenGapIds.has(gapId)) {
      throw new Error(`${gapId} appears more than once in selected gaps.`);
    }

    seenGapIds.add(gapId);
    groupById.get(category.categoryId).gaps.push(gap);
  }

  const missingCategorizedGapIds = [...CATEGORY_BY_GAP_ID.keys()].filter(
    (gapId) => !seenGapIds.has(gapId)
  );

  if (missingCategorizedGapIds.length > 0) {
    throw new Error(
      `Selected must-implement gaps are missing categorized gap(s): ${missingCategorizedGapIds.join(
        ", "
      )}.`
    );
  }

  return prioritizeInterviewQuestionsWithinImpactCategories(
    groups.filter((group) => group.gaps.length > 0),
    IMPACT_CATEGORIES
  );
}

function groupQuestionsByImpactCategory(questionInputs) {
  if (!Array.isArray(questionInputs)) {
    throw new TypeError("questionInputs must be an array.");
  }

  return groupMustImplementGapsByImpactCategory(
    generateImplementationQuestions(questionInputs)
  );
}

function groupQuestionsByImpactCategoryFromFile(reportPath) {
  return groupQuestionsByImpactCategory(
    generateImplementationQuestionsFromFile(reportPath).map((question) => ({
      worklistId: question.linkedGapId,
      decisionItem: question.decisionItem,
      classification: "must_implement",
      priorityBasis: question.priorityBasis,
      reportLink: question.reportLink,
      completionValidation: question.completionValidation,
    }))
  );
}

if (require.main === module) {
  const reportArgIndex = process.argv.indexOf("--report");
  const reportPath =
    reportArgIndex === -1 ? undefined : process.argv[reportArgIndex + 1];

  if (reportArgIndex !== -1 && !reportPath) {
    throw new Error("--report requires a path.");
  }

  process.stdout.write(
    `${JSON.stringify(groupQuestionsByImpactCategoryFromFile(reportPath), null, 2)}\n`
  );
}

module.exports = {
  IMPACT_CATEGORIES,
  groupMustImplementGapsByImpactCategory,
  groupQuestionsByImpactCategory,
  groupQuestionsByImpactCategoryFromFile,
};
