#!/usr/bin/env node
"use strict";

const {
  extractMustImplementQuestionInputsFromFile,
} = require("./extract-data-model-interview-question-inputs");

const QUESTION_PROMPTS_BY_WORKLIST_ID = {
  "MI-01":
    "Can assignedMemberId, assignedMemberIds, guideItemId, and userDeltaDays be removed outright, or do any current views need temporary compatibility mapping during migration?",
  "MI-02":
    "Should UI controls expose month/week/day DateComponents directly, or should existing day-based controls remain while ScheduleShiftService accepts richer DateComponents for guide and version migration paths?",
  "MI-03":
    "What exact user flow should hard-block a chain or solo shift when minIntervalFromPrevious is violated, and what field should carry a temporary interval-violation badge after confirmed done-to-pending revert?",
  "MI-04":
    "Should TodoRepository expose a dedicated overdue-pending query, or should HomeViewModel derive from the existing listener while still enforcing status == pending and window_end < today in window_end order?",
  "MI-05":
    "Should chain shifts own a dedicated runTransaction path first, or should they be implemented through the same actor-aware mutation helper that writes TodoActivity records for every lifecycle action?",
  "MI-06":
    "Should all Todo mutations be centralized behind an actor-aware repository method that writes before/after TodoSnapshot activities, or should lifecycle actions move first and leave creation/query paths separate?",
  "MI-07":
    "What is the canonical source for actorMemberId when an authenticated user has multiple parent/member records or when offline writes are queued?",
  "MI-08":
    "Should previous status for archive and deleted restore be stored on the Todo document, recovered from Activity Log, or modeled as a dedicated lifecycle snapshot field?",
  "MI-09":
    "Is today-and-future guide creation based on window_start >= today or window_end >= today for fuzzy windows whose start is past but end includes today?",
  "MI-10":
    "Where will versioned guide payloads live, and what identifier maps old rule Todos to new or removed rules during migration?",
  "MI-11":
    "Is the intended Activity feed global by family ordered by created_at, or must it also support Todo/member filters that require additional composite indexes?",
  "MI-12":
    "Is Extended Member creation allowed from the Todo subject picker in Phase 1, and should extended members be eligible as anchorRef owners only in Phase 2?",
};

const IMPACT_PRIORITY_WORKLIST_ORDER = [
  "MI-08",
  "MI-05",
  "MI-06",
  "MI-07",
  "MI-03",
  "MI-02",
  "MI-01",
  "MI-09",
  "MI-10",
  "MI-04",
  "MI-12",
  "MI-11",
];

const IMPACT_PRIORITY_BY_WORKLIST_ID = new Map(
  IMPACT_PRIORITY_WORKLIST_ORDER.map((worklistId, index) => [worklistId, index])
);

const FALLBACK_IMPACT_TIERS = Object.freeze({
  DATA_INTEGRITY_OR_LOSS: 0,
  BLOCKING_FUNCTIONALITY: 1,
  HIGH: 2,
  MEDIUM_HIGH: 3,
  MEDIUM: 4,
  LOW: 5,
  DEVELOPER_EXPERIENCE_OR_TEST_STABILITY: 5,
  UNKNOWN: 7,
});

function searchableInputText(input = {}) {
  return [
    input.decisionItem,
    input.priorityBasis,
    input.missingEvidence,
    input.expectedBehavior,
    input.implementationScope,
    input.completionValidation,
  ]
    .filter(Boolean)
    .join(" ")
    .toLowerCase();
}

function isDataIntegrityOrDataLossRisk(input = {}) {
  const searchableText = searchableInputText(input);

  return /\bdata[- ]loss\b/.test(searchableText) || /\bdata integrity\b/.test(searchableText);
}

function isBlockingFunctionalityGap(input = {}) {
  const searchableText = searchableInputText(input);

  return (
    /\bblocking functionality\b/.test(searchableText) ||
    /\bfunctionality blocker\b/.test(searchableText) ||
    /\bblocks? (?:core |user[- ]facing |critical )?functionality\b/.test(searchableText) ||
    /\bhard[- ]block\b/.test(searchableText)
  );
}

function isDeveloperExperienceOrTestStabilityGap(input = {}) {
  const searchableText = searchableInputText(input);

  return (
    /\bdeveloper experience\b/.test(searchableText) ||
    /\bdev(?:eloper)?[- ]?ex\b/.test(searchableText) ||
    /\btest stability\b/.test(searchableText) ||
    /\bflaky tests?\b/.test(searchableText)
  );
}

function assertMustImplementInput(input) {
  if (!input || typeof input !== "object") {
    throw new TypeError("Each question input must be an object.");
  }

  if (input.classification !== "must_implement") {
    throw new Error(
      `${input.worklistId || "unknown gap"} must be classified as must_implement.`
    );
  }

  for (const field of ["worklistId", "decisionItem", "priorityBasis", "reportLink"]) {
    if (!input[field]) {
      throw new Error(`${input.worklistId || "unknown gap"} is missing ${field}.`);
    }
  }
}

function buildFallbackQuestion(input) {
  return `What implementation decision still needs confirmation for ${input.worklistId} before ${input.expectedBehavior || input.decisionItem} can be completed and validated?`;
}

function fallbackImpactTier(input = {}) {
  if (isDataIntegrityOrDataLossRisk(input)) {
    return FALLBACK_IMPACT_TIERS.DATA_INTEGRITY_OR_LOSS;
  }

  if (isBlockingFunctionalityGap(input)) {
    return FALLBACK_IMPACT_TIERS.BLOCKING_FUNCTIONALITY;
  }

  if (isDeveloperExperienceOrTestStabilityGap(input)) {
    return FALLBACK_IMPACT_TIERS.DEVELOPER_EXPERIENCE_OR_TEST_STABILITY;
  }

  const normalized = String(input.priorityBasis || input).trim().toLowerCase();

  if (normalized.startsWith("high")) return FALLBACK_IMPACT_TIERS.HIGH;
  if (normalized.startsWith("medium-high")) return FALLBACK_IMPACT_TIERS.MEDIUM_HIGH;
  if (normalized.startsWith("medium")) return FALLBACK_IMPACT_TIERS.MEDIUM;
  if (normalized.startsWith("low")) return FALLBACK_IMPACT_TIERS.LOW;

  return FALLBACK_IMPACT_TIERS.UNKNOWN;
}

function compareQuestionInputPriority(left, right) {
  const leftExplicitRank = IMPACT_PRIORITY_BY_WORKLIST_ID.get(
    left.input.worklistId
  );
  const rightExplicitRank = IMPACT_PRIORITY_BY_WORKLIST_ID.get(
    right.input.worklistId
  );

  if (leftExplicitRank !== undefined || rightExplicitRank !== undefined) {
    if (leftExplicitRank === undefined) return 1;
    if (rightExplicitRank === undefined) return -1;
    return leftExplicitRank - rightExplicitRank;
  }

  const leftTier = fallbackImpactTier(left.input);
  const rightTier = fallbackImpactTier(right.input);

  if (leftTier !== rightTier) return leftTier - rightTier;

  return left.index - right.index;
}

function generateImplementationQuestion(input) {
  assertMustImplementInput(input);

  const prompt =
    QUESTION_PROMPTS_BY_WORKLIST_ID[input.worklistId] || buildFallbackQuestion(input);

  return {
    questionId: `${input.worklistId}-Q1`,
    linkedGapId: input.worklistId,
    decisionItem: input.decisionItem,
    priorityBasis: input.priorityBasis,
    interviewStatus: "ready",
    reportLink: input.reportLink,
    question: prompt,
    completionValidation: input.completionValidation,
  };
}

function generateImplementationQuestions(questionInputs) {
  if (!Array.isArray(questionInputs)) {
    throw new TypeError("questionInputs must be an array.");
  }

  return questionInputs
    .map((input, index) => ({ input, index }))
    .sort(compareQuestionInputPriority)
    .map(({ input }) => generateImplementationQuestion(input));
}

function generateImplementationQuestionsFromFile(reportPath) {
  return generateImplementationQuestions(
    extractMustImplementQuestionInputsFromFile(reportPath)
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
    `${JSON.stringify(generateImplementationQuestionsFromFile(reportPath), null, 2)}\n`
  );
}

module.exports = {
  FALLBACK_IMPACT_TIERS,
  IMPACT_PRIORITY_WORKLIST_ORDER,
  QUESTION_PROMPTS_BY_WORKLIST_ID,
  compareQuestionInputPriority,
  fallbackImpactTier,
  generateImplementationQuestion,
  generateImplementationQuestions,
  generateImplementationQuestionsFromFile,
  isBlockingFunctionalityGap,
  isDataIntegrityOrDataLossRisk,
  isDeveloperExperienceOrTestStabilityGap,
};
