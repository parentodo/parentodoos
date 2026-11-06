"use strict";

const { normalizeText, normalizeAnchor, stableJson } = require("./compare-records-normalize");
const path = require("path");
const crypto = require("crypto");
const {
  normalizeValidationStatus,
  inferSkippedPrerequisite,
  inferValidationBlocker,
  classifyValidationAttempt,
  validationFailureSignature,
  isExistingBaselineFailure,
  classifyValidationFailureRelationship,
} = require("./compare-records-validation");

function getDecisionSource(record) {
  return {
    path: record?.source?.path || "docs/data-model-decisions.md",
    line: record?.source?.line || record?.line || null,
    anchor: record?.source?.anchor || record?.anchor || null,
  };
}

function resolveDecisionSummary(decision = {}) {
  return (
    decision.decisionSummary ||
    decision.summary ||
    decision.title ||
    decision.decisionItem ||
    decision.id ||
    "Untitled data-model decision"
  );
}

function resolveCurrentCodeState(decision = {}, implementation = null) {
  const implementationCodeState = implementation?.codeState;

  if (typeof implementationCodeState === "string" && implementationCodeState.trim()) {
    return implementationCodeState.trim();
  }

  if (implementationCodeState?.summary) {
    return implementationCodeState.summary;
  }

  if (implementation?.currentCodeState) {
    return implementation.currentCodeState;
  }

  if (implementation?.codeStateSummary) {
    return implementation.codeStateSummary;
  }

  if (decision.codeState) {
    return decision.codeState;
  }

  if (implementation) {
    return "Implementation record found, but no current code state source data was provided.";
  }

  return "No implementation record found.";
}

function createStableWorklistItemId({
  source,
  sourceReferences,
  decisionItem,
  classification,
  codeState,
  missingEvidence,
  expectedBehavior,
} = {}) {
  const sourceIdentity = {
    path: source?.path || "docs/data-model-decisions.md",
    line: source?.line || null,
    anchor: source?.anchor || null,
  };
  const seed = stableJson({
    source: sourceIdentity,
    sourceReferences: (sourceReferences || []).map((reference) => normalizeText(reference)).sort(),
    decisionItem: normalizeText(decisionItem),
    classification: normalizeText(classification),
    codeState: normalizeText(codeState),
    missingEvidence: normalizeText(missingEvidence),
    expectedBehavior: normalizeText(expectedBehavior),
  });

  return `dmw-${crypto.createHash("sha256").update(seed).digest("hex").slice(0, 12)}`;
}

function sourceEquivalent(decision, implementation) {
  const decisionSource = getDecisionSource(decision);
  const implementationSource = getDecisionSource(implementation);

  if (normalizeText(decisionSource.path) !== normalizeText(implementationSource.path)) {
    return false;
  }

  if (
    decisionSource.anchor &&
    implementationSource.anchor &&
    normalizeAnchor(decisionSource.anchor) !== normalizeAnchor(implementationSource.anchor)
  ) {
    return false;
  }

  if (
    decisionSource.line !== null &&
    implementationSource.line !== null &&
    Number(decisionSource.line) !== Number(implementationSource.line)
  ) {
    return false;
  }

  return true;
}

function decisionEquivalent(decision, implementation) {
  if (!decision || !implementation) return false;
  if (normalizeText(decision.id) !== normalizeText(implementation.id)) return false;

  const decisionTitle = decision.title || decision.decisionItem;
  const implementationTitle = implementation.decisionItem || implementation.title;
  if (
    decisionTitle &&
    implementationTitle &&
    normalizeText(decisionTitle) !== normalizeText(implementationTitle)
  ) {
    return false;
  }

  return sourceEquivalent(decision, implementation);
}

function collectMismatchedFields(decision, implementation) {
  const comparableFields = [
    {
      field: "expectedBehavior",
      decisionValue: decision.decision,
      implementationValue: implementation.expectedBehaviorSource,
    },
    {
      field: "dataModel",
      decisionValue: decision.dataModel,
      implementationValue: implementation.dataModelSource,
    },
  ];

  return comparableFields
    .filter(({ decisionValue, implementationValue }) => {
      if (!decisionValue || !implementationValue) return false;
      return normalizeText(decisionValue) !== normalizeText(implementationValue);
    })
    .map(({ field }) => field);
}

function hasIncompleteCodeEvidence(implementation = {}) {
  const codeState = implementation.codeState || {};
  const evidence = implementation.implementationEvidence;

  if (
    implementation.incompleteCodeEvidence === true ||
    codeState.incompleteCodeEvidence === true ||
    normalizeText(codeState.evidenceCompleteness) === "incomplete" ||
    normalizeText(implementation.evidenceCompleteness) === "incomplete"
  ) {
    return true;
  }

  if (
    Array.isArray(implementation.missingImplementationTerms) &&
    implementation.missingImplementationTerms.length > 0
  ) {
    return true;
  }

  if (
    Array.isArray(codeState.missingImplementationTerms) &&
    codeState.missingImplementationTerms.length > 0
  ) {
    return true;
  }

  if (Array.isArray(evidence)) {
    if (evidence.length === 0) return true;

    return evidence.some((file) => {
      if (file.incompleteCodeEvidence === true) return true;
      if (normalizeText(file.evidenceCompleteness) === "incomplete") return true;
      if (Array.isArray(file.missingTerms) && file.missingTerms.length > 0) return true;
      return false;
    });
  }

  if (Number.isFinite(codeState.evidenceFileCount) && codeState.evidenceFileCount === 0) {
    return true;
  }

  return false;
}

function hasIncompleteDocumentationEvidence(decision = {}) {
  const documentationEvidence = decision.documentationEvidence;

  if (
    decision.incompleteDocumentationEvidence === true ||
    normalizeText(decision.documentationCompleteness) === "incomplete" ||
    normalizeText(decision.decisionCompleteness) === "incomplete"
  ) {
    return true;
  }

  if (
    Array.isArray(decision.missingDocumentationTerms) &&
    decision.missingDocumentationTerms.length > 0
  ) {
    return true;
  }

  if (Array.isArray(documentationEvidence)) {
    if (documentationEvidence.length === 0) return true;

    return documentationEvidence.some((entry) => {
      if (entry.incompleteDocumentationEvidence === true) return true;
      if (normalizeText(entry.documentationCompleteness) === "incomplete") return true;
      if (Array.isArray(entry.missingTerms) && entry.missingTerms.length > 0) return true;
      return false;
    });
  }

  return false;
}

function isDocumentedExclusion(record = {}) {
  const explicitClassification = normalizeText(
    record.classification || record.decisionClassification || record.status || record.scope
  );
  const nonImplementationRationale = normalizeText(
    [
      record.nonImplementationRationale,
      record.nonImplementationReason,
      record.exclusionRationale,
      record.deferredRationale,
      record.implementationDisposition,
    ].join(" ")
  );
  const hasExplicitNonImplementationRationale =
    /\b(non[-\s]?implementation|do not implement|not implemented in this branch|outside current branch|defer(?:red)?|phase 2|future branch|follow-up issue)\b/.test(
      nonImplementationRationale
    ) ||
    /(?:구현\s*제외|현재\s*브랜치\s*제외|이번\s*브랜치\s*제외|미구현|보류|미룸|추후|후속\s*이슈|phase\s*2)/.test(
      nonImplementationRationale
    );

  return (
    record.excludedFromCurrentBranch === true ||
    record.documentedExclusion === true ||
    Boolean(nonImplementationRationale && hasExplicitNonImplementationRationale) ||
    explicitClassification === "excluded" ||
    explicitClassification === "excluded from current branch" ||
    explicitClassification === "excluded_from_current_branch"
  );
}

function classifyComparison(decision, implementation) {
  if (isDocumentedExclusion(decision)) {
    return {
      classification: "excluded_from_current_branch",
      failureRelationship: "not_applicable",
      missingEvidence: "Decision unit is documented as excluded from the current branch.",
    };
  }

  if (!implementation) {
    return {
      classification: "must_implement",
      failureRelationship: "direct",
      missingEvidence: "No implementation record was generated for this decision record.",
    };
  }

  if (!decisionEquivalent(decision, implementation)) {
    return {
      classification: "needs_review",
      failureRelationship: "review_needed",
      missingEvidence:
        "An implementation record exists, but its id, title, or source identity does not match the decision record.",
    };
  }

  if (hasIncompleteDocumentationEvidence(decision)) {
    return {
      classification: "needs_review",
      failureRelationship: "review_needed",
      missingEvidence:
        "The implementation record matches this decision, but documented decision evidence is incomplete or ambiguous.",
    };
  }

  if (hasIncompleteCodeEvidence(implementation)) {
    return {
      classification: "needs_review",
      failureRelationship: "review_needed",
      missingEvidence:
        "The implementation record matches this decision, but tracked code evidence is incomplete or ambiguous.",
    };
  }

  const mismatchedFields = collectMismatchedFields(decision, implementation);
  if (mismatchedFields.length > 0) {
    return {
      classification: "must_implement",
      failureRelationship: "direct",
      missingEvidence: `Implementation record conflicts with decision record field(s): ${mismatchedFields.join(", ")}.`,
    };
  }

  return {
    classification: "completed_no_gap",
    failureRelationship: "not_applicable",
    missingEvidence: "",
  };
}

function compareDataModelRecords({ decisionRecords, implementationRecords }) {
  const implementationsById = new Map(
    (implementationRecords || []).map((record) => [normalizeText(record.id), record])
  );

  const comparedRecords = (decisionRecords || []).map((decision) => {
    const implementation = implementationsById.get(normalizeText(decision.id));
    const comparison = classifyComparison(decision, implementation);
    const source = getDecisionSource(decision);
    const codeState = resolveCurrentCodeState(decision, implementation);

    return {
      worklistItemId: createStableWorklistItemId({
        source,
        decisionItem: resolveDecisionSummary(decision),
        classification: comparison.classification,
        codeState,
        missingEvidence: comparison.missingEvidence,
        expectedBehavior: decision.decision || implementation?.expectedBehaviorSource || "",
      }),
      id: decision.id,
      decisionItem: resolveDecisionSummary(decision),
      decisionSummary: resolveDecisionSummary(decision),
      classification: comparison.classification,
      codeState,
      missingEvidence: comparison.missingEvidence,
      expectedBehavior: decision.decision || implementation?.expectedBehaviorSource || "",
      implementationScope: implementation?.implementationEvidence?.map((file) => file.path) || [],
      completionValidation: [],
      failureRelationship: comparison.failureRelationship,
      issueRequired:
        comparison.classification === "excluded_from_current_branch" ||
        comparison.classification === "needs_review",
      issueLink: null,
      issueBlocker: null,
      reportLink: `${source.path}${source.anchor || ""}`,
      implementationRecord: implementation || null,
    };
  });

  return {
    schemaVersion: 1,
    generatedAt: new Date().toISOString(),
    comparedRecords,
    summary: {
      total: comparedRecords.length,
      matches: comparedRecords.filter((record) =>
        record.classification === "completed_no_gap" || record.classification === "match"
      ).length,
      mustImplement: comparedRecords.filter((record) => record.classification === "must_implement").length,
      mismatches: comparedRecords.filter(
        (record) =>
          record.classification === "must_implement" &&
          /conflicts with decision record/.test(record.missingEvidence)
      ).length,
      missing: comparedRecords.filter(
        (record) =>
          record.classification === "must_implement" &&
          /No implementation record/.test(record.missingEvidence)
      ).length,
      needsReview: comparedRecords.filter((record) => record.classification === "needs_review").length,
      excluded: comparedRecords.filter((record) => record.classification === "excluded_from_current_branch").length,
    },
  };
}

module.exports = {
  normalizeText,
  normalizeAnchor,
  resolveDecisionSummary,
  resolveCurrentCodeState,
  createStableWorklistItemId,
  decisionEquivalent,
  collectMismatchedFields,
  hasIncompleteCodeEvidence,
  hasIncompleteDocumentationEvidence,
  isDocumentedExclusion,
  compareDataModelRecords,
};
