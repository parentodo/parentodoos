#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  IMPACT_CATEGORIES,
  groupMustImplementGapsByImpactCategory,
  groupQuestionsByImpactCategory,
  groupQuestionsByImpactCategoryFromFile,
} = require("./group-data-model-must-implement-gaps-by-impact");
const {
  IMPACT_PRIORITY_WORKLIST_ORDER,
} = require("./generate-data-model-implementation-questions");

const reportPath = path.resolve(
  __dirname,
  "..",
  "docs",
  "data-model-implementation-gap-report.md"
);

const fixtureInputs = IMPACT_PRIORITY_WORKLIST_ORDER.map((worklistId) => ({
  worklistId,
  decisionItem: `${worklistId} fixture decision`,
  classification: "must_implement",
  priorityBasis: "high impact.",
  expectedBehavior: `${worklistId} expected behavior.`,
  completionValidation: `${worklistId} validation.`,
  reportLink: `docs/data-model-implementation-gap-report.md#${worklistId.toLowerCase()}`,
}));

const fixtureGroups = groupQuestionsByImpactCategory(fixtureInputs);
const fixtureGapGroups = groupMustImplementGapsByImpactCategory(fixtureInputs);
const expectedCategoryOrder = IMPACT_CATEGORIES.map((category) => category.categoryId);
const dataRiskCategory = IMPACT_CATEGORIES[0];
const lowestImpactCategory = IMPACT_CATEGORIES[IMPACT_CATEGORIES.length - 1];

assert.strictEqual(
  dataRiskCategory.categoryId,
  "data-integrity-loss",
  "Data integrity and data-loss risk gaps must be the first impact category."
);
assert.match(
  dataRiskCategory.title,
  /Data Integrity.*Data Loss/,
  "The first impact category must explicitly represent data integrity and data loss risks."
);

assert.deepStrictEqual(
  fixtureGroups.map((group) => group.categoryId),
  expectedCategoryOrder,
  "Impact groups must render in the configured category order."
);

assert.deepStrictEqual(
  IMPACT_CATEGORIES.slice(0, 2).map((category) => category.categoryId),
  ["data-integrity-loss", "blocking-functionality"],
  "Blocking functionality gaps must be assigned the second impact priority after data integrity/data-loss risks."
);
assert.strictEqual(
  lowestImpactCategory.categoryId,
  "developer-experience-test-stability",
  "Developer-experience/test-stability gaps must map to the lowest configured impact priority."
);
assert.strictEqual(
  expectedCategoryOrder[expectedCategoryOrder.length - 1],
  "developer-experience-test-stability",
  "Developer-experience/test-stability must remain after every higher-impact configured category."
);
assert(
  IMPACT_CATEGORIES.findIndex(
    (category) => category.categoryId === "blocking-functionality"
  ) <
    IMPACT_CATEGORIES.findIndex(
      (category) =>
        category.categoryId === "developer-experience-test-stability"
    ),
  "Blocking functionality gaps must sort before developer-experience/test-stability gaps."
);

assert.deepStrictEqual(
  fixtureGapGroups.map((group) => ({
    categoryId: group.categoryId,
    gapIds: group.gaps.map((gap) => gap.worklistId),
  })),
  IMPACT_CATEGORIES.map((category) => ({
    categoryId: category.categoryId,
    gapIds: category.gapIds,
  })),
  "Raw must-implement gap records must remain in their configured impact category buckets."
);

const fixtureMembership = new Map();
for (const group of fixtureGroups) {
  for (const gap of group.gaps) {
    assert(
      !fixtureMembership.has(gap.linkedGapId),
      `${gap.linkedGapId} appears under more than one fixture impact category.`
    );
    fixtureMembership.set(gap.linkedGapId, group.categoryId);
  }
}

assert.deepStrictEqual(
  [...fixtureMembership.keys()].sort(),
  [...IMPACT_PRIORITY_WORKLIST_ORDER].sort(),
  "Every selected fixture gap must appear in exactly one impact category."
);

assert.throws(
  () => groupQuestionsByImpactCategory(fixtureInputs.slice(0, -1)),
  /missing categorized gap/,
  "The grouping helper must reject selected gap sets missing a configured MI gap."
);

const liveGroups = groupQuestionsByImpactCategoryFromFile(reportPath);
const liveMembership = new Map();

for (const group of liveGroups) {
  for (const gap of group.gaps) {
    assert(
      !liveMembership.has(gap.linkedGapId),
      `${gap.linkedGapId} appears under more than one live impact category.`
    );
    liveMembership.set(gap.linkedGapId, group.categoryId);
  }
}

assert.deepStrictEqual(
  [...liveMembership.keys()].sort(),
  [...IMPACT_PRIORITY_WORKLIST_ORDER].sort(),
  "Every selected live must-implement gap must appear in exactly one impact category."
);

function extractImpactGroupingSection(markdown) {
  const match = markdown.match(
    /^## Must-Implement Impact Grouping\s*$\n(?<body>[\s\S]*?)^## Implementation Interview Questions\s*$/m
  );
  assert(match?.groups?.body, "Report must contain Must-Implement Impact Grouping before interview questions.");
  return match.groups.body;
}

const report = fs.readFileSync(reportPath, "utf8");
const groupingSection = extractImpactGroupingSection(report);
const reportMembership = new Map();
const categoryHeadings = [
  ...groupingSection.matchAll(/^### (?<title>.+)\s*$/gm),
];

assert.strictEqual(
  categoryHeadings.length,
  IMPACT_CATEGORIES.length,
  "Report must render every configured impact category."
);

for (let index = 0; index < categoryHeadings.length; index += 1) {
  const categoryHeading = categoryHeadings[index];
  const nextCategoryHeading = categoryHeadings[index + 1];
  const categoryBodyStart = categoryHeading.index + categoryHeading[0].length;
  const categoryBodyEnd = nextCategoryHeading
    ? nextCategoryHeading.index
    : groupingSection.length;
  const categoryBody = groupingSection.slice(categoryBodyStart, categoryBodyEnd);
  const category = IMPACT_CATEGORIES.find(
    (candidate) => candidate.title === categoryHeading.groups.title
  );
  assert(category, `Unexpected report impact category: ${categoryHeading.groups.title}`);

  const gapIds = [
    ...categoryBody.matchAll(/^\- \*\*(?<gapId>MI-\d{2}):\*\*/gm),
  ].map((match) => match.groups.gapId);

  assert.deepStrictEqual(
    gapIds,
    category.gapIds,
    `${category.title} must contain only its configured gap ids.`
  );

  for (const gapId of gapIds) {
    assert(
      !reportMembership.has(gapId),
      `${gapId} appears under more than one report impact category.`
    );
    reportMembership.set(gapId, category.categoryId);
  }
}

assert.deepStrictEqual(
  [...reportMembership.keys()].sort(),
  [...IMPACT_PRIORITY_WORKLIST_ORDER].sort(),
  "Every selected report gap must appear only under its impact category."
);

const implementationQuestionSection = report.match(
  /^## Implementation Interview Questions\s*$\n(?<body>[\s\S]*?)^Interview status:/m
);
assert(
  implementationQuestionSection?.groups?.body,
  "Report must contain an Implementation Interview Questions section before interview status."
);

const renderedInterviewQuestionGapIds = [
  ...implementationQuestionSection.groups.body.matchAll(/^\d+\. \*\*(?<gapId>MI-\d{2})\b/gm),
].map((match) => match.groups.gapId);
const dataRiskGapIds = dataRiskCategory.gapIds;
const blockingFunctionalityGapIds = IMPACT_CATEGORIES.find(
  (category) => category.categoryId === "blocking-functionality"
).gapIds;
const developerExperienceGapIds = IMPACT_CATEGORIES.find(
  (category) => category.categoryId === "developer-experience-test-stability"
).gapIds;
const otherCategoryGapIds = IMPACT_CATEGORIES.slice(1).flatMap(
  (category) => category.gapIds
);

assert.deepStrictEqual(
  renderedInterviewQuestionGapIds.slice(0, dataRiskGapIds.length),
  dataRiskGapIds,
  "Implementation interview questions must place all data integrity/data-loss risk gaps first."
);
assert(
  renderedInterviewQuestionGapIds
    .slice(dataRiskGapIds.length)
    .every((gapId) => otherCategoryGapIds.includes(gapId)),
  "Only non-data-risk category gaps may appear after the leading data-risk interview questions."
);
assert.deepStrictEqual(
  renderedInterviewQuestionGapIds.slice(
    dataRiskGapIds.length,
    dataRiskGapIds.length + blockingFunctionalityGapIds.length
  ),
  blockingFunctionalityGapIds,
  "Implementation interview questions must place blocking functionality gaps immediately after data integrity/data-loss risk gaps."
);
assert.deepStrictEqual(
  renderedInterviewQuestionGapIds.slice(-developerExperienceGapIds.length),
  developerExperienceGapIds,
  "Developer-experience/test-stability interview questions must render after all higher-impact implementation categories."
);
assert(
  Math.max(
    ...blockingFunctionalityGapIds.map((gapId) =>
      renderedInterviewQuestionGapIds.indexOf(gapId)
    )
  ) <
    Math.min(
      ...developerExperienceGapIds.map((gapId) =>
        renderedInterviewQuestionGapIds.indexOf(gapId)
      )
    ),
  "Blocking functionality interview questions must sort before developer-experience/test-stability questions."
);

console.log(
  "Grouped selected must-implement data-model gaps by impact category with data-risk interview questions first."
);
