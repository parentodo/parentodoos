#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  generateImplementationQuestionsFromFile,
} = require("./generate-data-model-implementation-questions");
const { IMPACT_CATEGORIES } = require("./group-data-model-must-implement-gaps-by-impact");

const reportPath = path.resolve(
  __dirname,
  "../..",
  "docs",
  "data-model-implementation-gap-report.md"
);
const report = fs.readFileSync(reportPath, "utf8");

function parseFallbackFirstPromptRecord(markdown) {
  const match = markdown.match(
    /^Fallback first-prompt record if the full prioritized question list is unavailable:\n\n(?<body>(?:^- .+\n?)+)/m
  );

  assert(
    match?.groups?.body,
    "Report must store a fallback first-prompt record for the full-list-unavailable case."
  );

  const fields = {};
  for (const line of match.groups.body.trim().split("\n")) {
    const fieldMatch = line.match(/^- \*\*(?<label>[^:]+):\*\* (?<value>.+)$/);
    assert(fieldMatch, `Fallback prompt record line is malformed: ${line}`);
    fields[fieldMatch.groups.label] = fieldMatch.groups.value.trim();
  }

  return fields;
}

function stripInlineCode(value) {
  return value.replace(/`/g, "");
}

const fallbackRecord = parseFallbackFirstPromptRecord(report);
const firstQuestion = generateImplementationQuestionsFromFile(reportPath)[0];
const expectedCategory = IMPACT_CATEGORIES.find((category) =>
  category.gapIds.includes(firstQuestion.linkedGapId)
);

assert(expectedCategory, `${firstQuestion.linkedGapId} must have an impact category.`);
assert.strictEqual(
  fallbackRecord["Linked gap"],
  `\`${firstQuestion.linkedGapId}\``,
  "Fallback prompt must be linked to the first prioritized implementation gap."
);
assert.strictEqual(
  fallbackRecord.Prompt,
  firstQuestion.question,
  "Fallback prompt must store the same prompt as the generated first interview question."
);
assert.strictEqual(
  stripInlineCode(fallbackRecord["Impact category"]),
  `${expectedCategory.title} (${expectedCategory.categoryId})`,
  "Fallback prompt must be associated with the first question's impact category."
);
assert.strictEqual(
  fallbackRecord["Priority basis"],
  firstQuestion.priorityBasis,
  "Fallback prompt must preserve the first question's impact basis."
);
assert.strictEqual(
  stripInlineCode(fallbackRecord["Report link"]),
  firstQuestion.reportLink,
  "Fallback prompt must point back to the first question's report item."
);

console.log(
  `Recorded fallback first implementation-interview prompt for ${firstQuestion.linkedGapId} under ${expectedCategory.title}.`
);
