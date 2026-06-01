#!/usr/bin/env node
"use strict";

const assert = require("assert");
const {
  IMPACT_CATEGORIES,
  groupQuestionsByImpactCategory,
} = require("./group-data-model-must-implement-gaps-by-impact");
const {
  renderInterviewQuestionList,
} = require("./render-data-model-interview-question-list");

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
  priorityBasis: `${worklistId} priority basis.`,
  expectedBehavior: `${worklistId} expected behavior.`,
  completionValidation: `${worklistId} validation.`,
  reportLink: `docs/data-model-implementation-gap-report.md#${worklistId.toLowerCase()}`,
}));

const groupedQuestions = groupQuestionsByImpactCategory(reversedInputs);
const renderedList = renderInterviewQuestionList(groupedQuestions);

const renderedCategoryTitles = [
  ...renderedList.matchAll(/^### (?<title>.+)$/gm),
].map((match) => match.groups.title);

assert.deepStrictEqual(
  renderedCategoryTitles,
  IMPACT_CATEGORIES.map((category) => category.title),
  "Rendered interview list must preserve the configured category grouping order."
);

for (const category of IMPACT_CATEGORIES) {
  const categoryStart = renderedList.indexOf(`### ${category.title}`);
  assert.notStrictEqual(
    categoryStart,
    -1,
    `${category.title} must be present in the rendered interview list.`
  );

  const nextCategory = IMPACT_CATEGORIES[IMPACT_CATEGORIES.indexOf(category) + 1];
  const categoryEnd = nextCategory
    ? renderedList.indexOf(`### ${nextCategory.title}`)
    : renderedList.length;
  const categoryBody = renderedList.slice(categoryStart, categoryEnd);
  const renderedGapIds = [
    ...categoryBody.matchAll(/^\d+\.\d+\. \*\*(?<gapId>MI-\d{2}):/gm),
  ].map((match) => match.groups.gapId);

  assert.deepStrictEqual(
    renderedGapIds,
    category.gapIds,
    `${category.title} must preserve configured intra-category ordering end to end.`
  );

  for (const gapId of category.gapIds) {
    assert(
      categoryBody.includes(`**${gapId}: ${gapId} fixture decision**`) &&
        categoryBody.includes(`Question: `) &&
        categoryBody.includes(`${gapId} fixture decision`) &&
        categoryBody.includes(`${gapId} validation.`) &&
        categoryBody.includes(`#${gapId.toLowerCase()}`),
      `${gapId} rendered item must preserve question context, validation, and report link.`
    );
  }
}

assert.throws(
  () => renderInterviewQuestionList(null),
  /groupedQuestions must be an array/
);
assert.throws(
  () => renderInterviewQuestionList([{ categoryId: "broken", title: "Broken" }]),
  /missing a gaps array/
);

console.log(
  "Rendered final data-model interview-question list with category grouping and intra-category order preserved."
);
