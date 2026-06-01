#!/usr/bin/env node
"use strict";

const assert = require("assert");
const { parseDataModelDecisions } = require("./parse-data-model-decisions");
const { extractImplementationRecords } = require("./extract-data-model-implementation-records");
const {
  classifyValidationAttempt,
  classifyValidationFailureRelationship,
  compareDataModelRecords,
  createStableWorklistItemId,
  decisionEquivalent,
  hasIncompleteCodeEvidence,
  hasIncompleteDocumentationEvidence,
  inferSkippedPrerequisite,
  inferValidationBlocker,
  isExistingBaselineFailure,
  isDocumentedExclusion,
  resolveCurrentCodeState,
  resolveDecisionSummary,
} = require("./compare-data-model-records");

const markdown = `
# Fixture

> 작성일: 2026-04-22

## 2. 주요 결정 사항 (확정된 결정만)

### 2.1. ShiftIntent 편집 모델

#### 결정

\`ShiftIntent\` stores a parent edit as \`DateComponents\`.

#### 데이터 모델

\`Todo.shiftIntent\` persists the edit intent.

## 3. Other
`;

const parsed = parseDataModelDecisions(markdown);
const trackedFiles = [
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
];
const contents = {
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift": `
    enum ShiftIntent {
      case relativeOffset(DateComponents)
    }
  `,
};

const extracted = extractImplementationRecords({
  cwd: "/fixture",
  parsed,
  trackedFiles,
  readFile: (filePath) => contents[filePath] || "",
});

const decision = parsed.decisionRecords[0];
const implementation = extracted.implementationRecords[0];

assert.strictEqual(decisionEquivalent(decision, implementation), true);

const compared = compareDataModelRecords({
  decisionRecords: parsed.decisionRecords,
  implementationRecords: extracted.implementationRecords,
});

assert.strictEqual(compared.schemaVersion, 1);
assert.strictEqual(compared.summary.total, 1);
assert.strictEqual(compared.summary.matches, 1);
assert.strictEqual(compared.summary.mismatches, 0);
assert.strictEqual(compared.summary.missing, 0);
assert.strictEqual(compared.summary.needsReview, 0);
assert.strictEqual(compared.summary.excluded, 0);

const matched = compared.comparedRecords[0];
assert.match(matched.worklistItemId, /^dmw-[0-9a-f]{12}$/);
assert.strictEqual(matched.id, "2.1");
assert.strictEqual(matched.decisionItem, "ShiftIntent 편집 모델");
assert.strictEqual(matched.decisionSummary, "ShiftIntent 편집 모델");
assert.strictEqual(matched.classification, "completed_no_gap");
assert.strictEqual(matched.issueRequired, false);
assert.strictEqual(matched.failureRelationship, "not_applicable");
assert.deepStrictEqual(matched.implementationScope, [
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
]);
assert.strictEqual(matched.reportLink, "docs/data-model-decisions.md#21-shiftintent-편집-모델");

const decisionWithDocumentedCodeState = {
  ...decision,
  codeState: "Documented manual status should not override compared implementation input.",
};
const comparedCurrentCodeState = compareDataModelRecords({
  decisionRecords: [decisionWithDocumentedCodeState],
  implementationRecords: [implementation],
});
assert.strictEqual(
  resolveCurrentCodeState(decisionWithDocumentedCodeState, implementation),
  "Found tracked working-tree code evidence in 1 data-model file(s)."
);
assert.strictEqual(
  comparedCurrentCodeState.comparedRecords[0].codeState,
  "Found tracked working-tree code evidence in 1 data-model file(s)."
);

const implementationWithoutCodeStateSource = {
  ...implementation,
  codeState: undefined,
};
const comparedMissingCurrentCodeState = compareDataModelRecords({
  decisionRecords: [decision],
  implementationRecords: [implementationWithoutCodeStateSource],
});
assert.strictEqual(
  resolveCurrentCodeState(decision, implementationWithoutCodeStateSource),
  "Implementation record found, but no current code state source data was provided."
);
assert.strictEqual(
  comparedMissingCurrentCodeState.comparedRecords[0].codeState,
  "Implementation record found, but no current code state source data was provided."
);

const stableIdInput = {
  source: {
    path: "docs/data-model-decisions.md",
    line: 1,
    anchor: "#21-shiftintent-편집-모델",
  },
  decisionItem: "ShiftIntent 편집 모델",
  classification: "completed_no_gap",
  codeState: "Found tracked working-tree code evidence in 1 data-model file(s).",
  missingEvidence: "",
  expectedBehavior: "`ShiftIntent` stores a parent edit as `DateComponents`.",
};
assert.strictEqual(
  createStableWorklistItemId(stableIdInput),
  createStableWorklistItemId({
    expectedBehavior: stableIdInput.expectedBehavior,
    missingEvidence: stableIdInput.missingEvidence,
    codeState: stableIdInput.codeState,
    classification: stableIdInput.classification,
    decisionItem: stableIdInput.decisionItem,
    source: stableIdInput.source,
  })
);
assert.notStrictEqual(
  createStableWorklistItemId(stableIdInput),
  createStableWorklistItemId({
    ...stableIdInput,
    missingEvidence: "No implementation record was generated for this decision record.",
  })
);
assert.notStrictEqual(
  createStableWorklistItemId(stableIdInput),
  createStableWorklistItemId({
    ...stableIdInput,
    source: {
      ...stableIdInput.source,
      line: Number(stableIdInput.source.line) + 1,
    },
  })
);
assert.strictEqual(
  createStableWorklistItemId({
    ...stableIdInput,
    sourceReferences: ["docs/data-model-decisions.md:20", "docs/data-model-decisions.md:10"],
  }),
  createStableWorklistItemId({
    ...stableIdInput,
    sourceReferences: ["docs/data-model-decisions.md:10", "docs/data-model-decisions.md:20"],
  })
);
assert.notStrictEqual(
  createStableWorklistItemId({
    ...stableIdInput,
    sourceReferences: ["docs/data-model-decisions.md:10"],
  }),
  createStableWorklistItemId({
    ...stableIdInput,
    sourceReferences: ["docs/data-model-decisions.md:11"],
  })
);

const incompleteImplementation = {
  ...implementation,
  codeState: {
    ...implementation.codeState,
    summary:
      "Found only enum-level tracked code evidence; repository shift behavior and Gregorian single-apply evidence are incomplete.",
    incompleteCodeEvidence: true,
  },
  implementationEvidence: [
    {
      path: "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
      matchedTerms: ["ShiftIntent"],
      missingTerms: ["DateComponents"],
    },
  ],
};

assert.strictEqual(hasIncompleteCodeEvidence(incompleteImplementation), true);

const needsReviewFromIncompleteEvidence = compareDataModelRecords({
  decisionRecords: parsed.decisionRecords,
  implementationRecords: [incompleteImplementation],
});

assert.strictEqual(needsReviewFromIncompleteEvidence.summary.total, 1);
assert.strictEqual(needsReviewFromIncompleteEvidence.summary.matches, 0);
assert.strictEqual(needsReviewFromIncompleteEvidence.summary.needsReview, 1);

const needsReviewRecord = needsReviewFromIncompleteEvidence.comparedRecords[0];
assert.strictEqual(needsReviewRecord.classification, "needs_review");
assert.strictEqual(needsReviewRecord.issueRequired, true);
assert.strictEqual(needsReviewRecord.failureRelationship, "review_needed");
assert.match(needsReviewRecord.missingEvidence, /tracked code evidence is incomplete or ambiguous/);
assert.strictEqual(
  needsReviewRecord.codeState,
  "Found only enum-level tracked code evidence; repository shift behavior and Gregorian single-apply evidence are incomplete."
);
assert.deepStrictEqual(needsReviewRecord.implementationScope, [
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
]);

const incompleteDocumentationDecision = {
  ...decision,
  documentationCompleteness: "incomplete",
  missingDocumentationTerms: ["hard-block UX owner", "confirmation state"],
};

assert.strictEqual(hasIncompleteDocumentationEvidence(incompleteDocumentationDecision), true);

const needsReviewFromIncompleteDocumentation = compareDataModelRecords({
  decisionRecords: [incompleteDocumentationDecision],
  implementationRecords: [implementation],
});

assert.strictEqual(needsReviewFromIncompleteDocumentation.summary.total, 1);
assert.strictEqual(needsReviewFromIncompleteDocumentation.summary.matches, 0);
assert.strictEqual(needsReviewFromIncompleteDocumentation.summary.needsReview, 1);

const incompleteDocumentationRecord =
  needsReviewFromIncompleteDocumentation.comparedRecords[0];
assert.strictEqual(incompleteDocumentationRecord.classification, "needs_review");
assert.strictEqual(incompleteDocumentationRecord.issueRequired, true);
assert.strictEqual(incompleteDocumentationRecord.failureRelationship, "review_needed");
assert.match(
  incompleteDocumentationRecord.missingEvidence,
  /documented decision evidence is incomplete or ambiguous/
);
assert.strictEqual(
  incompleteDocumentationRecord.codeState,
  "Found tracked working-tree code evidence in 1 data-model file(s)."
);

const conflictingImplementation = {
  ...implementation,
  expectedBehaviorSource: "`ShiftIntent` stores only an absolute target date.",
};

const mismatched = compareDataModelRecords({
  decisionRecords: parsed.decisionRecords,
  implementationRecords: [conflictingImplementation],
});

assert.strictEqual(mismatched.summary.total, 1);
assert.strictEqual(mismatched.summary.matches, 0);
assert.strictEqual(mismatched.summary.mustImplement, 1);
assert.strictEqual(mismatched.summary.mismatches, 1);
assert.strictEqual(mismatched.summary.missing, 0);
assert.strictEqual(mismatched.summary.needsReview, 0);

const mismatch = mismatched.comparedRecords[0];
assert.strictEqual(mismatch.classification, "must_implement");
assert.strictEqual(mismatch.issueRequired, false);
assert.strictEqual(mismatch.failureRelationship, "direct");
assert.match(mismatch.missingEvidence, /expectedBehavior/);

const changedImplementationFailure = classifyValidationFailureRelationship({
  status: "failed",
  relatedDataModelEvidence: [mismatch],
});
assert.strictEqual(changedImplementationFailure, "directly_related");

const unrelatedExistingFailure = classifyValidationFailureRelationship({
  status: "failed",
  relatedDataModelEvidence: [],
  existingFailure: true,
});
assert.strictEqual(unrelatedExistingFailure, "unrelated/existing");

const baselineArchitectureFailure = {
  command: "cd parentodo-ios && scripts/check-architecture.sh Parentodo/Sources",
  status: "failed",
  failureSignature:
    "Models/ListenerHandle.swift imports Firebase; ViewModels/LoginViewModel+MagicLink.swift does not end with ViewModel.swift; missing @Observable",
};
const currentArchitectureFailure = {
  command: "cd parentodo-ios && scripts/check-architecture.sh Parentodo/Sources",
  status: "failed",
  failureSignature:
    "Models/ListenerHandle.swift imports Firebase; ViewModels/LoginViewModel+MagicLink.swift does not end with ViewModel.swift; missing @Observable",
};

assert.strictEqual(
  isExistingBaselineFailure(currentArchitectureFailure, baselineArchitectureFailure),
  true
);
assert.strictEqual(
  classifyValidationFailureRelationship({
    currentResult: currentArchitectureFailure,
    baselineResult: baselineArchitectureFailure,
    relatedDataModelEvidence: [mismatch],
  }),
  "unrelated/existing"
);

const currentBranchDataModelFailure = {
  command: "node scripts/compare-data-model-records.test.js",
  status: "failed",
  failureSignature: "Implementation record conflicts with expectedBehavior",
};
assert.strictEqual(
  isExistingBaselineFailure(currentBranchDataModelFailure, baselineArchitectureFailure),
  false
);
assert.strictEqual(
  classifyValidationFailureRelationship({
    currentResult: currentBranchDataModelFailure,
    baselineResult: baselineArchitectureFailure,
    relatedDataModelEvidence: [mismatch],
  }),
  "directly_related"
);

assert.strictEqual(
  classifyValidationFailureRelationship({
    status: "failed",
    environmentBlocker: true,
    relatedDataModelEvidence: [mismatch],
  }),
  "environment/tooling"
);

assert.strictEqual(
  inferValidationBlocker({
    command: "firebase emulators:exec --only auth,firestore",
    status: "failed",
    stderr: "listen EPERM on 127.0.0.1:8080 while starting the Firestore emulator",
  }),
  "unavailable_services"
);

const blockedValidationAttempt = classifyValidationAttempt(
  {
    command: "cd parentodo-ios/ArchitectureRules && swift build",
    status: "failed",
    stderr: "sandbox-exec: sandbox_apply: Operation not permitted",
  },
  { relatedDataModelEvidence: [mismatch] }
);
assert.strictEqual(blockedValidationAttempt.status, "blocked");
assert.strictEqual(blockedValidationAttempt.failureRelationship, "blocked");
assert.strictEqual(blockedValidationAttempt.blockerCategory, "permissions");

const missingDependencyAttempt = classifyValidationAttempt({
  command: "xcodebuild test",
  status: "failed",
  stderr: "github.com could not resolve while resolving SwiftPM packages",
});
assert.strictEqual(missingDependencyAttempt.status, "blocked");
assert.strictEqual(missingDependencyAttempt.failureRelationship, "blocked");
assert.strictEqual(missingDependencyAttempt.blockerCategory, "missing_dependencies");

assert.strictEqual(
  inferSkippedPrerequisite({
    command: "npm run typecheck",
    status: "skipped",
    summary: "Skipped because prerequisite npm install did not pass.",
  }),
  "skipped_prerequisite"
);

const skippedPrerequisiteAttempt = classifyValidationAttempt({
  command: "npm run typecheck",
  status: "skipped",
  summary: "Skipped because prerequisite npm install did not pass.",
});
assert.strictEqual(skippedPrerequisiteAttempt.status, "incomplete");
assert.strictEqual(skippedPrerequisiteAttempt.failureRelationship, "incomplete");
assert.strictEqual(skippedPrerequisiteAttempt.incompleteCategory, "skipped_prerequisite");

assert.strictEqual(
  classifyValidationFailureRelationship({
    status: "skipped",
    relatedDataModelEvidence: [mismatch],
  }),
  "incomplete"
);

const unrelatedImplementation = {
  ...implementation,
  id: "2.99",
  decisionItem: "Unrelated decision",
};

const missing = compareDataModelRecords({
  decisionRecords: parsed.decisionRecords,
  implementationRecords: [unrelatedImplementation],
});

assert.strictEqual(missing.summary.total, 1);
assert.strictEqual(missing.summary.matches, 0);
assert.strictEqual(missing.summary.mustImplement, 1);
assert.strictEqual(missing.summary.mismatches, 0);
assert.strictEqual(missing.summary.missing, 1);
assert.strictEqual(missing.summary.needsReview, 0);
assert.strictEqual(missing.summary.excluded, 0);

const missingRecord = missing.comparedRecords[0];
assert.strictEqual(missingRecord.classification, "must_implement");
assert.strictEqual(missingRecord.issueRequired, false);
assert.strictEqual(missingRecord.failureRelationship, "direct");
assert.strictEqual(missingRecord.codeState, "No implementation record found.");
assert.match(missingRecord.missingEvidence, /No implementation record/);
assert.deepStrictEqual(missingRecord.implementationScope, []);
assert.strictEqual(missingRecord.implementationRecord, null);

const documentedExclusion = {
  id: "EX-01",
  title: "Cloud Functions deletion lifecycle and Auth onDelete",
  classification: "excluded from current branch",
  codeState: "Backend deletion scheduling is outside the current iOS-only branch.",
  decision: "Create a follow-up issue instead of implementing Cloud Functions in this branch.",
  source: {
    path: "docs/firestore-data-model-contract.md",
    anchor: "#excluded-scope",
  },
};

assert.strictEqual(isDocumentedExclusion(documentedExclusion), true);

const explicitNonImplementationRationaleExclusion = {
  id: "EX-02",
  title: "Export before family deletion",
  nonImplementationRationale:
    "This is a data-model decision entry, but implementation is deferred to a future branch and should be tracked with a follow-up issue.",
  codeState: "A local issue artifact exists; no tracked export implementation is expected on this branch.",
  decision: "Define export behavior before destructive family deletion outside this branch.",
  source: {
    path: "docs/data-model-decisions.md",
    anchor: "#export-before-family-deletion",
  },
};

assert.strictEqual(isDocumentedExclusion(explicitNonImplementationRationaleExclusion), true);

const comparedWithExclusion = compareDataModelRecords({
  decisionRecords: [documentedExclusion, explicitNonImplementationRationaleExclusion],
  implementationRecords: [],
});

assert.strictEqual(comparedWithExclusion.summary.total, 2);
assert.strictEqual(comparedWithExclusion.summary.matches, 0);
assert.strictEqual(comparedWithExclusion.summary.mismatches, 0);
assert.strictEqual(comparedWithExclusion.summary.missing, 0);
assert.strictEqual(comparedWithExclusion.summary.needsReview, 0);
assert.strictEqual(comparedWithExclusion.summary.excluded, 2);

const excludedRecord = comparedWithExclusion.comparedRecords[0];
assert.strictEqual(excludedRecord.classification, "excluded_from_current_branch");
assert.strictEqual(excludedRecord.issueRequired, true);
assert.strictEqual(excludedRecord.failureRelationship, "not_applicable");
assert.strictEqual(
  excludedRecord.codeState,
  "Backend deletion scheduling is outside the current iOS-only branch."
);
assert.match(excludedRecord.missingEvidence, /excluded from the current branch/);
assert.strictEqual(
  excludedRecord.reportLink,
  "docs/firestore-data-model-contract.md#excluded-scope"
);

const rationaleExcludedRecord = comparedWithExclusion.comparedRecords[1];
assert.strictEqual(rationaleExcludedRecord.classification, "excluded_from_current_branch");
assert.strictEqual(rationaleExcludedRecord.issueRequired, true);
assert.strictEqual(rationaleExcludedRecord.failureRelationship, "not_applicable");
assert.strictEqual(
  rationaleExcludedRecord.codeState,
  "A local issue artifact exists; no tracked export implementation is expected on this branch."
);
assert.match(rationaleExcludedRecord.missingEvidence, /excluded from the current branch/);
assert.strictEqual(
  rationaleExcludedRecord.reportLink,
  "docs/data-model-decisions.md#export-before-family-deletion"
);

const clearMissingDecision = {
  id: "2.2",
  title: "Pending overdue rescheduling query",
  decision:
    "Repository code must expose a pending overdue Todo query ordered by window end.",
  dataModel:
    "`todos` are queried by `status = pending` and `window_end < today`.",
  source: {
    path: "docs/data-model-decisions.md",
    anchor: "#22-pending-overdue-rescheduling-query",
  },
};

const clearNonNeedsReviewUnits = compareDataModelRecords({
  decisionRecords: [
    decision,
    clearMissingDecision,
    documentedExclusion,
    explicitNonImplementationRationaleExclusion,
  ],
  implementationRecords: [conflictingImplementation],
});

assert.strictEqual(clearNonNeedsReviewUnits.summary.total, 4);
assert.strictEqual(clearNonNeedsReviewUnits.summary.matches, 0);
assert.strictEqual(clearNonNeedsReviewUnits.summary.mustImplement, 2);
assert.strictEqual(clearNonNeedsReviewUnits.summary.mismatches, 1);
assert.strictEqual(clearNonNeedsReviewUnits.summary.missing, 1);
assert.strictEqual(clearNonNeedsReviewUnits.summary.needsReview, 0);
assert.strictEqual(clearNonNeedsReviewUnits.summary.excluded, 2);
assert.deepStrictEqual(
  clearNonNeedsReviewUnits.comparedRecords.map((record) => record.classification),
  [
    "must_implement",
    "must_implement",
    "excluded_from_current_branch",
    "excluded_from_current_branch",
  ]
);
assert(
  clearNonNeedsReviewUnits.comparedRecords.every(
    (record) => record.classification !== "needs_review"
  )
);
assert.strictEqual(clearNonNeedsReviewUnits.comparedRecords[0].issueRequired, false);
assert.strictEqual(clearNonNeedsReviewUnits.comparedRecords[1].issueRequired, false);
assert.strictEqual(clearNonNeedsReviewUnits.comparedRecords[2].issueRequired, true);
assert.strictEqual(clearNonNeedsReviewUnits.comparedRecords[3].issueRequired, true);

const decisionWithSummary = {
  id: "2.3",
  title: "Verbose heading used for anchors",
  decisionSummary: "Create pending overdue Todo query",
  decision: "Repository code must expose a pending overdue Todo query ordered by window end.",
  dataModel: "`todos` are queried by `status = pending` and `window_end < today`.",
  source: {
    path: "docs/data-model-decisions.md",
    anchor: "#23-verbose-heading-used-for-anchors",
  },
};

const decisionWithoutSummary = {
  id: "2.4",
  title: "Fallback summary comes from title",
  decision: "Runtime surfaces must not expose legacy assignment fields.",
  dataModel: "`Todo` omits legacy assignee fields.",
  source: {
    path: "docs/data-model-decisions.md",
    anchor: "#24-fallback-summary-comes-from-title",
  },
};

assert.strictEqual(
  resolveDecisionSummary(decisionWithSummary),
  "Create pending overdue Todo query"
);
assert.strictEqual(
  resolveDecisionSummary(decisionWithoutSummary),
  "Fallback summary comes from title"
);
assert.strictEqual(
  resolveDecisionSummary({ id: "2.5" }),
  "2.5"
);

const comparedDecisionSummaries = compareDataModelRecords({
  decisionRecords: [decisionWithSummary, decisionWithoutSummary],
  implementationRecords: [],
});

assert.strictEqual(
  comparedDecisionSummaries.comparedRecords[0].decisionSummary,
  "Create pending overdue Todo query"
);
assert.strictEqual(
  comparedDecisionSummaries.comparedRecords[0].decisionItem,
  "Create pending overdue Todo query"
);
assert.strictEqual(
  comparedDecisionSummaries.comparedRecords[1].decisionSummary,
  "Fallback summary comes from title"
);
assert.strictEqual(
  comparedDecisionSummaries.comparedRecords[1].decisionItem,
  "Fallback summary comes from title"
);

console.log(
  "Comparator classified equivalent records as completed/no-gap, incomplete code and documentation evidence as needs-review, conflicting records and non-corresponding implementation records as must-implement units, baseline-existing and directly related validation failures, blocked and incomplete validation attempts, documented/non-implementation-rationale exclusions as excluded implementation units, clear non-needs-review units outside the needs-review bucket when evidence is sufficient, and report item decision summaries from present or fallback decision source data."
);
