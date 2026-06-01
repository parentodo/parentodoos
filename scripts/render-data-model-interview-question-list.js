#!/usr/bin/env node
"use strict";

const {
  groupQuestionsByImpactCategoryFromFile,
} = require("./group-data-model-must-implement-gaps-by-impact");

function assertQuestionGroup(group) {
  if (!group || typeof group !== "object") {
    throw new TypeError("Each question group must be an object.");
  }

  if (!group.title) {
    throw new Error(`${group.categoryId || "unknown category"} is missing a title.`);
  }

  if (!Array.isArray(group.gaps)) {
    throw new Error(`${group.categoryId || group.title} is missing a gaps array.`);
  }
}

function assertQuestion(question) {
  if (!question || typeof question !== "object") {
    throw new TypeError("Each interview question must be an object.");
  }

  for (const field of [
    "questionId",
    "linkedGapId",
    "decisionItem",
    "question",
    "reportLink",
  ]) {
    if (!question[field]) {
      throw new Error(`${question.linkedGapId || "unknown question"} is missing ${field}.`);
    }
  }
}

function renderQuestion(groupIndex, questionIndex, question) {
  assertQuestion(question);

  const ordinal = `${groupIndex + 1}.${questionIndex + 1}`;

  return [
    `${ordinal}. **${question.linkedGapId}: ${question.decisionItem}**`,
    `   - Question: ${question.question}`,
    `   - Priority basis: ${question.priorityBasis}`,
    `   - Completion validation: ${question.completionValidation}`,
    `   - Report link: ${question.reportLink}`,
  ].join("\n");
}

function renderInterviewQuestionList(groupedQuestions) {
  if (!Array.isArray(groupedQuestions)) {
    throw new TypeError("groupedQuestions must be an array.");
  }

  return groupedQuestions
    .map((group, groupIndex) => {
      assertQuestionGroup(group);

      const renderedQuestions = group.gaps.map((question, questionIndex) =>
        renderQuestion(groupIndex, questionIndex, question)
      );

      return [`### ${group.title}`, "", ...renderedQuestions].join("\n\n");
    })
    .join("\n\n");
}

function renderInterviewQuestionListFromFile(reportPath) {
  return renderInterviewQuestionList(groupQuestionsByImpactCategoryFromFile(reportPath));
}

if (require.main === module) {
  const reportArgIndex = process.argv.indexOf("--report");
  const reportPath =
    reportArgIndex === -1 ? undefined : process.argv[reportArgIndex + 1];

  if (reportArgIndex !== -1 && !reportPath) {
    throw new Error("--report requires a path.");
  }

  process.stdout.write(`${renderInterviewQuestionListFromFile(reportPath)}\n`);
}

module.exports = {
  renderInterviewQuestionList,
  renderInterviewQuestionListFromFile,
};
