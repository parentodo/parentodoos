#!/usr/bin/env node
"use strict";

const assert = require("assert");
const { renderReportItem } = require("./render-data-model-gap-report-item");

const noAmbiguityItem = renderReportItem({
  worklistId: "MI-99",
  decisionItem: "Canonical actor metadata",
  codeState: "Tracked code has no unresolved ambiguity; implementation work is known.",
  classification: "must_implement",
  expectedBehavior: "Writes carry canonical actor metadata.",
  issueRequired: false,
  remainingQuestions: [],
  reportLink: "docs/data-model-implementation-gap-report.md#mi-99-canonical-actor-metadata",
});

assert.match(noAmbiguityItem, /^### MI-99 Canonical actor metadata/m);
assert.match(noAmbiguityItem, /\*\*Classification:\*\* `must_implement`\./);
assert.doesNotMatch(
  noAmbiguityItem,
  /Remaining implementation questions/,
  "Items with no unresolved ambiguity must not render a Remaining implementation questions field."
);

const whitespaceOnlyQuestionsItem = renderReportItem({
  worklistId: "EX-99",
  decisionItem: "Deferred backend purge",
  classification: "excluded_from_current_branch",
  issueRequired: true,
  remainingQuestions: [" ", "\n\t"],
});

assert.doesNotMatch(
  whitespaceOnlyQuestionsItem,
  /Remaining implementation questions/,
  "Blank question entries must be treated as no unresolved ambiguity."
);

const ambiguousItem = renderReportItem({
  worklistId: "NR-99",
  decisionItem: "Ownership deletion UX",
  classification: "needs_review",
  issueRequired: true,
  remainingQuestions: [
    "Who can remove another parent?",
    "Which boundary writes delete_scheduled_at?",
  ],
});

assert.match(
  ambiguousItem,
  /\*\*Remaining implementation questions:\*\* Who can remove another parent\? Which boundary writes delete_scheduled_at\?/
);

console.log(
  "Rendered report items omit remaining implementation questions when no unresolved ambiguity exists and include them when questions are present."
);
