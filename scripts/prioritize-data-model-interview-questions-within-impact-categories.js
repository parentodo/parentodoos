#!/usr/bin/env node
"use strict";

function getQuestionGapId(question) {
  return question?.linkedGapId || question?.worklistId;
}

function prioritizeInterviewQuestionsWithinImpactCategory(
  questions,
  gapIdPriorityOrder
) {
  if (!Array.isArray(questions)) {
    throw new TypeError("questions must be an array.");
  }

  if (!Array.isArray(gapIdPriorityOrder)) {
    throw new TypeError("gapIdPriorityOrder must be an array.");
  }

  const priorityByGapId = new Map(
    gapIdPriorityOrder.map((gapId, index) => [gapId, index])
  );

  return questions
    .map((question, index) => {
      const gapId = getQuestionGapId(question);
      const priority = priorityByGapId.get(gapId);

      if (!gapId) {
        throw new Error("Interview question is missing linkedGapId/worklistId.");
      }

      if (priority === undefined) {
        throw new Error(`${gapId} is missing a category priority order.`);
      }

      return { question, index, priority };
    })
    .sort((left, right) => left.priority - right.priority || left.index - right.index)
    .map(({ question }) => question);
}

function prioritizeInterviewQuestionsWithinImpactCategories(groups, categories) {
  if (!Array.isArray(groups)) {
    throw new TypeError("groups must be an array.");
  }

  if (!Array.isArray(categories)) {
    throw new TypeError("categories must be an array.");
  }

  const categoryById = new Map(
    categories.map((category) => [category.categoryId, category])
  );

  return groups.map((group) => {
    const category = categoryById.get(group?.categoryId);

    if (!category) {
      throw new Error(`${group?.categoryId || "unknown category"} has no priority order.`);
    }

    return {
      ...group,
      gaps: prioritizeInterviewQuestionsWithinImpactCategory(
        group.gaps,
        category.gapIds
      ),
    };
  });
}

module.exports = {
  getQuestionGapId,
  prioritizeInterviewQuestionsWithinImpactCategories,
  prioritizeInterviewQuestionsWithinImpactCategory,
};
