#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const { extractExcludedAndNeedsReviewItems } = require("./extract-data-model-gap-worklist");
const {
  validateCoverageOutcomes,
} = require("../tools/validate-data-model-coverage-outcomes");

const reportPath = path.resolve(
  __dirname,
  "../..",
  "docs",
  "data-model-implementation-gap-report.md"
);
const report = fs.readFileSync(reportPath, "utf8");
const coverageValidation = validateCoverageOutcomes(report);

assert.deepStrictEqual(
  coverageValidation.summary,
  {
    completed_no_gap: 10,
    must_implement: 12,
    excluded_from_current_branch: 3,
    needs_review: 2,
  },
  "Each extracted data-model item must have exactly one acceptable coverage outcome."
);

function collectReportItems(sectionBody, idPrefix) {
  const headingMatches = [
    ...sectionBody.matchAll(
      new RegExp(`^### (?<id>${idPrefix}-\\d{2}) (?<title>.+)$`, "gm")
    ),
  ];

  return headingMatches.map((match, index) => {
    const nextMatch = headingMatches[index + 1];
    const bodyStart = match.index + match[0].length;
    const bodyEnd = nextMatch ? nextMatch.index : sectionBody.length;

    return {
      groups: {
        ...match.groups,
        body: sectionBody.slice(bodyStart, bodyEnd),
      },
    };
  });
}

function parseMarkdownField(body, label) {
  const escapedLabel = label.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = body.match(
    new RegExp(
      `^\\*\\*${escapedLabel}:\\*\\*\\s*(?<value>[\\s\\S]*?)(?:\\n\\*\\*|\\n\\n|$)`,
      "m"
    )
  );

  return match?.groups?.value?.trim() || null;
}

const mustImplementSection = report.match(
  /## Must-Implement Gaps\n\n(?<body>[\s\S]*?)\n## Excluded From Current Branch/
);

assert(mustImplementSection, "Report must contain a Must-Implement Gaps section.");

const itemMatches = collectReportItems(mustImplementSection.groups.body, "MI");

const expectedMustImplementIds = Array.from(
  { length: 12 },
  (_, index) => `MI-${String(index + 1).padStart(2, "0")}`
);
const renderedMustImplementIds = itemMatches.map(({ groups }) => groups.id);

assert.deepStrictEqual(
  renderedMustImplementIds,
  expectedMustImplementIds,
  "Must-Implement Gaps section must render exactly 12 MI section headings in order."
);

const phaseOneStatusLabelMatches = [
  ...mustImplementSection.groups.body.matchAll(/^\*\*Phase 1 implementation status:\*\*/gm),
];

assert.strictEqual(
  phaseOneStatusLabelMatches.length,
  expectedMustImplementIds.length,
  "Must-Implement Gaps section must render exactly 12 Phase 1 implementation status labels."
);

const nonAmbiguousQuestionFieldFailures = [
  ...itemMatches,
  ...collectReportItems(
    report.match(
      /## Excluded From Current Branch\n\n(?<body>[\s\S]*?)\n## Needs Review/
    )?.groups?.body || "",
    "EX"
  ),
].flatMap(({ groups }) => {
  const remainingQuestions = parseMarkdownField(groups.body, "Remaining implementation questions");
  return remainingQuestions
    ? [`${groups.id} renders Remaining implementation questions despite no unresolved ambiguity.`]
    : [];
});

assert.deepStrictEqual(
  nonAmbiguousQuestionFieldFailures,
  [],
  `Non-ambiguous report items must omit Remaining implementation questions:\n- ${nonAmbiguousQuestionFieldFailures.join("\n- ")}`
);

const missingClassification = itemMatches
  .filter(({ groups }) => !/\*\*Classification:\*\* `must_implement`\./.test(groups.body))
  .map(({ groups }) => `${groups.id} ${groups.title}`);

assert.deepStrictEqual(
  missingClassification,
  [],
  `MI items missing must_implement classification: ${missingClassification.join(", ")}`
);

const expectedImplementationWorkTerms = new Map([
  ["MI-01", ["assignedMemberId", "guideItemId", "userDeltaDays", "subject"]],
  ["MI-02", ["DateComponents", "Calendar(identifier: .gregorian)", "deltaDays", "nanosecond"]],
  ["MI-03", ["minIntervalFromPrevious", "previous rule-based Todo", "suggested minimum date"]],
  ["MI-04", ["status == pending", "window_end < today", "rescheduling panel"]],
  ["MI-05", ["runTransaction", "latest snapshot", "one chain-shift activity"]],
  ["MI-06", ["TodoSnapshot", "todoReschedule", "append-only"]],
  ["MI-07", ["updatedBy", "completedBy", "updated_by", "completed_by"]],
  ["MI-08", ["deleted_at", "pending_purge_at", "restore", "permanent-delete"]],
  ["MI-09", ["today provider", "window_end", "created Todo counts"]],
  ["MI-10", ["approved version payload", "scheduleRule", "guideVersion", "sortOrder"]],
  ["MI-11", ["firestore.indexes.json", "createdAt", "todo_id"]],
  ["MI-12", ["subject picker", "Extended Member", "subject_kind"]],
]);

const expectedMissingEvidenceTerms = new Map([
  ["MI-01", ["persistence boundary", "runtime model", "legacy concepts"]],
  ["MI-02", ["shift engine", "DateComponents semantics", "Gregorian"]],
  ["MI-03", ["Storage exists", "medical safety behavior"]],
  ["MI-04", ["query boundary", "repository/API contract", "ad hoc filtering"]],
  ["MI-05", ["Batch atomicity", "optimistic-concurrency retry", "activity consistency"]],
  ["MI-06", ["append-only collection", "not used by application writes"]],
  ["MI-07", ["who changed", "completed a Todo"]],
  ["MI-08", ["Lifecycle fields", "user-visible transition semantics"]],
  ["MI-09", ["historical backlogs"]],
  ["MI-10", ["metadata-only"]],
  ["MI-11", ["index shape", "activity schema"]],
  ["MI-12", ["schema is ready", "creation/select flow"]],
]);

const expectedBehaviorTerms = new Map([
  ["MI-01", ["Runtime Todo/Guide surfaces", "subject", "status only"]],
  ["MI-02", ["DateComponents deltas", "Calendar(identifier: .gregorian)"]],
  ["MI-03", ["previous rule-based Todo", "block save"]],
  ["MI-04", ["pending overdue Todos", "terminal", "active windows"]],
  ["MI-05", ["transaction", "one activity document", "retry exhaustion"]],
  ["MI-06", ["Todo creation", "snapshot-complete activity entries"]],
  ["MI-07", ["actor member ID", "updated_by", "completed_by"]],
  ["MI-08", ["Archive", "restore", "permanent-delete confirmation"]],
  ["MI-09", ["skips items", "window_end", "today"]],
  ["MI-10", ["new rule set", "eligible subscription Todos"]],
  ["MI-11", ["activity feed query", "activity timestamp field"]],
  ["MI-12", ["select any member", "extended label", "subject pair"]],
]);

const expectedPhaseOneStatusTerms = new Map([
  ["MI-01", ["Sub-AC", "runtime", "legacy"]],
  ["MI-02", ["Sub-AC", "DateComponents", "Gregorian"]],
  ["MI-03", ["Sub-AC", "ScheduleIntervalValidator", "pending"]],
  ["MI-04", ["Sub-AC", "overdue", "pending"]],
  ["MI-05", ["Sub-AC", "transaction", "activity"]],
  ["MI-06", ["Sub-AC", "TodoSnapshot", "activity"]],
  ["MI-07", ["runtime decoding", "updated_by", "completed_by"]],
  ["MI-08", ["Sub-AC", "archive", "permanent-delete"]],
  ["MI-09", ["Sub-AC", "GuideTodoCreationFilter", "window_end"]],
  ["MI-10", ["Sub-AC", "guide version", "migration"]],
  ["MI-11", ["Sub-AC", "index", "activity feed"]],
  ["MI-12", ["Sub-AC", "subject", "Extended Member"]],
]);

const evidenceAndBehaviorFailures = itemMatches.flatMap(({ groups }) => {
  const codeState = parseMarkdownField(groups.body, "Code state");
  const missingEvidence = parseMarkdownField(groups.body, "Missing evidence");
  const expectedBehavior = parseMarkdownField(groups.body, "Expected behavior");
  const phaseOneStatus = parseMarkdownField(groups.body, "Phase 1 implementation status");
  const expectedEvidenceTerms = expectedMissingEvidenceTerms.get(groups.id) || [];
  const expectedBehaviorItemTerms = expectedBehaviorTerms.get(groups.id) || [];
  const expectedStatusTerms = expectedPhaseOneStatusTerms.get(groups.id) || [];
  const itemFailures = [];
  const codeStateIndex = groups.body.indexOf("**Code state:**");
  const missingEvidenceIndex = groups.body.indexOf("**Missing evidence:**");
  const phaseOneStatusIndex = groups.body.indexOf("**Phase 1 implementation status:**");

  if (!codeState) {
    itemFailures.push(`${groups.id} is missing Code state.`);
  } else if (codeState.length < 80) {
    itemFailures.push(`${groups.id} Code state is too short to preserve implementation evidence.`);
  }

  if (codeStateIndex < 0 || missingEvidenceIndex < 0 || codeStateIndex > missingEvidenceIndex) {
    itemFailures.push(`${groups.id} Code state must appear before Missing evidence.`);
  }

  if (!phaseOneStatus) {
    itemFailures.push(`${groups.id} is missing Phase 1 implementation status.`);
  } else {
    if (phaseOneStatus.length < 120) {
      itemFailures.push(`${groups.id} Phase 1 implementation status is too short to be actionable.`);
    }

    if (phaseOneStatus === codeState) {
      itemFailures.push(`${groups.id} Phase 1 implementation status must be distinct from Code state.`);
    }

    for (const term of expectedStatusTerms) {
      if (!phaseOneStatus.includes(term)) {
        itemFailures.push(`${groups.id} Phase 1 implementation status missing specific term: ${term}.`);
      }
    }
  }

  if (phaseOneStatusIndex === codeStateIndex || phaseOneStatusIndex === missingEvidenceIndex) {
    itemFailures.push(`${groups.id} Phase 1 implementation status must be a separate field.`);
  }

  if (!missingEvidence) {
    itemFailures.push(`${groups.id} is missing Missing evidence.`);
  } else {
    if (missingEvidence.length < 40) {
      itemFailures.push(`${groups.id} Missing evidence is too short to be explanatory.`);
    }

    for (const term of expectedEvidenceTerms) {
      if (!missingEvidence.includes(term)) {
        itemFailures.push(`${groups.id} Missing evidence missing specific term: ${term}.`);
      }
    }
  }

  if (!expectedBehavior) {
    itemFailures.push(`${groups.id} is missing Expected behavior.`);
  } else {
    if (expectedBehavior.length < 60) {
      itemFailures.push(`${groups.id} Expected behavior is too short to be verifiable.`);
    }

    for (const term of expectedBehaviorItemTerms) {
      if (!expectedBehavior.includes(term)) {
        itemFailures.push(`${groups.id} Expected behavior missing specific term: ${term}.`);
      }
    }
  }

  return itemFailures;
});

assert.deepStrictEqual(
  evidenceAndBehaviorFailures,
  [],
  `Invalid must-implement Code state, Phase 1 implementation status, Missing evidence, or Expected behavior fields:\n- ${evidenceAndBehaviorFailures.join("\n- ")}`
);

const implementationWorkFailures = itemMatches.flatMap(({ groups }) => {
  const implementationWork = parseMarkdownField(groups.body, "Implementation work");
  const expectedTerms = expectedImplementationWorkTerms.get(groups.id) || [];
  const itemFailures = [];

  if (!implementationWork) {
    itemFailures.push(`${groups.id} is missing Implementation work.`);
    return itemFailures;
  }

  if (implementationWork.length < 140) {
    itemFailures.push(`${groups.id} Implementation work is too short to be actionable.`);
  }

  if (!/[`,]/.test(implementationWork)) {
    itemFailures.push(`${groups.id} Implementation work lacks concrete identifiers or clauses.`);
  }

  for (const term of expectedTerms) {
    if (!implementationWork.includes(term)) {
      itemFailures.push(`${groups.id} Implementation work missing specific term: ${term}.`);
    }
  }

  return itemFailures;
});

assert.deepStrictEqual(
  implementationWorkFailures,
  [],
  `Invalid must-implement Implementation work fields:\n- ${implementationWorkFailures.join("\n- ")}`
);

const expectedImplementationScopeTerms = new Map([
  ["MI-01", ["TodoRecordsRepository", "mapping/projection repository", "view models/views"]],
  ["MI-02", ["ScheduleShiftService", "FamilyDataStore", "view models"]],
  ["MI-03", ["schedule validation service", "reschedule coordinator/view model", "ScheduleShiftService"]],
  ["MI-04", ["TodoRepositoryProtocol", "TodoRepository", "home/reschedule state"]],
  ["MI-05", ["TodoRepositoryProtocol", "TodoRepository", "FamilyDataStore.applyShiftWithChain"]],
  ["MI-06", ["repository mutation methods", "snapshot projection/encoding", "tests"]],
  ["MI-07", ["repository APIs", "auth/member actor resolution", "Todo"]],
  ["MI-08", ["lifecycle service/repository methods", "UI/view-model state", "tests"]],
  ["MI-09", ["TodoRepository.createFromGuide", "tests", "onboarding/selection expectations"]],
  ["MI-10", ["guide bundle version source", "repository migration method", "schedule resolver"]],
  ["MI-11", ["firestore.indexes.json", "activity query code"]],
  ["MI-12", ["onboarding/member repository", "New/Edit UI/view model", "tests"]],
]);

const implementationScopeFailures = itemMatches.flatMap(({ groups }) => {
  const implementationScope = parseMarkdownField(groups.body, "Implementation scope");
  const expectedTerms = expectedImplementationScopeTerms.get(groups.id) || [];
  const itemFailures = [];

  if (!implementationScope) {
    itemFailures.push(`${groups.id} is missing Implementation scope.`);
    return itemFailures;
  }

  if (implementationScope.length < 45) {
    itemFailures.push(`${groups.id} Implementation scope is too short to be actionable.`);
  }

  if (
    !implementationScope.includes(",") ||
    !/repository|service|view model|UI|tests|firestore/i.test(implementationScope)
  ) {
    itemFailures.push(`${groups.id} Implementation scope must name concrete files, components, or behavior areas.`);
  }

  for (const term of expectedTerms) {
    if (!implementationScope.includes(term)) {
      itemFailures.push(`${groups.id} Implementation scope missing specific term: ${term}.`);
    }
  }

  return itemFailures;
});

assert.deepStrictEqual(
  implementationScopeFailures,
  [],
  `Invalid must-implement Implementation scope fields:\n- ${implementationScopeFailures.join("\n- ")}`
);

const expectedCompletionValidationTerms = new Map([
  ["MI-01", ["assignedMemberId", "guideItemId", "userDeltaDays", "firebase emulators:exec"]],
  ["MI-02", ["ScheduleShiftServiceTests", "DateComponents", "Calendar(identifier: .gregorian)", "nanosecond"]],
  ["MI-03", ["same-subscription", "custom Todo exclusion", "suggested minimum date", "revert confirmation"]],
  ["MI-04", ["status == pending", "window_end < today", "window_end order", "deleted"]],
  ["MI-05", ["runTransaction", "latest snapshot", "todoChainShift", "retry exhaustion"]],
  ["MI-06", ["TodoActivity", "TodoSnapshot", "append-only", "update/delete"]],
  ["MI-07", ["updated_by", "completed_by", "done-to-pending", "snapshot"]],
  ["MI-08", ["deleted_at", "pending_purge_at", "permanent-delete", "archived-member"]],
  ["MI-09", ["today/calendar provider", "window_end", "subscription metadata", "created Todo counts"]],
  ["MI-10", ["approved version payload", "scheduleRule", "guideVersion", "sortOrder"]],
  ["MI-11", ["firestore.indexes.json", "created_at", "createdAt", "todo_id"]],
  ["MI-12", ["subject picker", "Extended Member", "subject_kind", "subject reference"]],
]);

const completionValidationFailures = itemMatches.flatMap(({ groups }) => {
  const completionValidation = parseMarkdownField(groups.body, "Completion validation");
  const expectedTerms = expectedCompletionValidationTerms.get(groups.id) || [];
  const itemFailures = [];

  if (!completionValidation) {
    itemFailures.push(`${groups.id} is missing Completion validation.`);
    return itemFailures;
  }

  if (completionValidation.length < 180) {
    itemFailures.push(`${groups.id} Completion validation is too short to be actionable.`);
  }

  if (!completionValidation.includes("Pass when")) {
    itemFailures.push(`${groups.id} Completion validation must state a pass condition.`);
  }

  if (!/[`]/.test(completionValidation)) {
    itemFailures.push(`${groups.id} Completion validation lacks concrete command, suite, field, or identifier formatting.`);
  }

  for (const term of expectedTerms) {
    if (!completionValidation.includes(term)) {
      itemFailures.push(`${groups.id} Completion validation missing specific term: ${term}.`);
    }
  }

  return itemFailures;
});

assert.deepStrictEqual(
  completionValidationFailures,
  [],
  `Invalid must-implement Completion validation fields:\n- ${completionValidationFailures.join("\n- ")}`
);

const excludedSection = report.match(
  /## Excluded From Current Branch\n\n(?<body>[\s\S]*?)\n## Needs Review/
);

assert(excludedSection, "Report must contain an Excluded From Current Branch section.");

const excludedItemMatches = collectReportItems(excludedSection.groups.body, "EX");

assert(
  excludedItemMatches.length > 0,
  "Excluded From Current Branch section must contain EX items."
);

const excludedClassificationFailures = excludedItemMatches
  .filter(
    ({ groups }) =>
      !/\*\*Classification:\*\* `excluded_from_current_branch`\./.test(groups.body)
  )
  .map(({ groups }) => `${groups.id} ${groups.title}`);

assert.deepStrictEqual(
  excludedClassificationFailures,
  [],
  `EX items missing excluded_from_current_branch classification: ${excludedClassificationFailures.join(", ")}`
);

const excludedIssueRequirementFailures = excludedItemMatches
  .filter(({ groups }) => !/\*\*Issue required:\*\* yes\./.test(groups.body))
  .map(({ groups }) => `${groups.id} ${groups.title}`);

assert.deepStrictEqual(
  excludedIssueRequirementFailures,
  [],
  `EX items missing issue-required marker: ${excludedIssueRequirementFailures.join(", ")}`
);

const needsReviewSection = report.match(
  /## Needs Review\n\n(?<body>[\s\S]*?)\n## Excluded and Needs-Review Worklist/
);

assert(needsReviewSection, "Report must contain a Needs Review section.");

const needsReviewItemMatches = collectReportItems(needsReviewSection.groups.body, "NR");

assert(needsReviewItemMatches.length > 0, "Needs Review section must contain NR items.");

const needsReviewClassificationFailures = needsReviewItemMatches
  .filter(({ groups }) => !/\*\*Classification:\*\* `needs_review`\./.test(groups.body))
  .map(({ groups }) => `${groups.id} ${groups.title}`);

assert.deepStrictEqual(
  needsReviewClassificationFailures,
  [],
  `NR items missing needs_review classification: ${needsReviewClassificationFailures.join(", ")}`
);

const needsReviewIssueRequirementFailures = needsReviewItemMatches
  .filter(({ groups }) => !/\*\*Issue required:\*\* yes\./.test(groups.body))
  .map(({ groups }) => `${groups.id} ${groups.title}`);

assert.deepStrictEqual(
  needsReviewIssueRequirementFailures,
  [],
  `NR items missing issue-required marker: ${needsReviewIssueRequirementFailures.join(", ")}`
);

const expectedNeedsReviewQuestionTerms = new Map([
  [
    "NR-01",
    ["authorized", "self-leave", "family-name confirmation", "delete_scheduled_at", "notified"],
  ],
  ["NR-02", ["Phase 1", "midpoint", "sortOrder", "silent rebalance", "immutable"]],
]);

const needsReviewQuestionFailures = needsReviewItemMatches.flatMap(({ groups }) => {
  const remainingQuestions = parseMarkdownField(groups.body, "Remaining implementation questions");
  const expectedTerms = expectedNeedsReviewQuestionTerms.get(groups.id) || [];
  const itemFailures = [];

  if (!remainingQuestions) {
    itemFailures.push(`${groups.id} is missing Remaining implementation questions.`);
    return itemFailures;
  }

  if (remainingQuestions.length < 120) {
    itemFailures.push(`${groups.id} Remaining implementation questions are too short to be actionable.`);
  }

  if (!remainingQuestions.includes("?")) {
    itemFailures.push(`${groups.id} Remaining implementation questions must include at least one question mark.`);
  }

  for (const term of expectedTerms) {
    if (!remainingQuestions.includes(term)) {
      itemFailures.push(`${groups.id} Remaining implementation questions missing specific term: ${term}.`);
    }
  }

  return itemFailures;
});

assert.deepStrictEqual(
  needsReviewQuestionFailures,
  [],
  `Invalid needs-review Remaining implementation questions fields:\n- ${needsReviewQuestionFailures.join("\n- ")}`
);

console.log(
  `Validated ${itemMatches.length} must-implement, ${excludedItemMatches.length} excluded, and ${needsReviewItemMatches.length} needs-review report item classifications plus specific MI missing evidence, expected behavior, implementation scope, implementation work, Phase 1 implementation status, completion validation, and NR remaining implementation questions in ${path.relative(
    path.resolve(__dirname, "../.."),
    reportPath
  )}.`
);

const extractedWorklist = extractExcludedAndNeedsReviewItems(report);
const issueRequiredItems = extractedWorklist.worklistItems.filter(
  (item) => item.issueRequired === true
);

assert.deepStrictEqual(
  issueRequiredItems.map((item) => item.worklistId),
  ["EX-01", "EX-02", "EX-03", "NR-01", "NR-02"],
  "Report must preserve the expected issue-required worklist items."
);

const missingIssueOutcome = issueRequiredItems
  .filter((item) => {
    const hasIssueLink = typeof item.issueLink === "string" && item.issueLink.length > 0;
    const hasIssueBlocker =
      typeof item.issueBlocker === "string" && item.issueBlocker.length > 0;
    const hasSpecificBlocker =
      hasIssueBlocker &&
      item.issueBlocker.includes("GITHUB_TOKEN") &&
      item.issueBlocker.includes("gh issue list") &&
      item.issueBlocker.includes("api.github.com");

    return hasIssueLink === hasIssueBlocker || (!hasIssueLink && !hasSpecificBlocker);
  })
  .map((item) => item.worklistId);

assert.deepStrictEqual(
  missingIssueOutcome,
  [],
  `Issue-required items must have exactly one GitHub issue link or specific per-item blocker: ${missingIssueOutcome.join(", ")}`
);

const requiredIssueBodyLabels = [
  "Background:",
  "Reason:",
  "Expected follow-up:",
  "Completion condition:",
  "Report:",
];

const invalidIssuePayloads = issueRequiredItems.flatMap((item) => {
  const payload = item.githubIssuePayload || {};
  const failures = [];

  if (!payload.title || !payload.title.startsWith("[data-model]")) {
    failures.push(`${item.worklistId} issue payload title must start with [data-model].`);
  }

  if (!payload.body || typeof payload.body !== "string") {
    failures.push(`${item.worklistId} issue payload body is missing.`);
    return failures;
  }

  for (const label of requiredIssueBodyLabels) {
    if (!payload.body.includes(label)) {
      failures.push(`${item.worklistId} issue payload body is missing ${label}`);
    }
  }

  if (!payload.body.includes(item.reportLink)) {
    failures.push(`${item.worklistId} issue payload body must include the report link.`);
  }

  if (!payload.completionCondition || payload.completionCondition.length < 20) {
    failures.push(`${item.worklistId} issue payload must include a concrete completionCondition.`);
  }

  return failures;
});

assert.deepStrictEqual(
  invalidIssuePayloads,
  [],
  `Invalid GitHub issue payloads:\n- ${invalidIssuePayloads.join("\n- ")}`
);

console.log(
  `Validated ${issueRequiredItems.length} issue-required worklist items carry GitHub issue links or specific blockers and complete GitHub issue payloads.`
);
