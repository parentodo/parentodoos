#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { parseFile } = require("./parse-data-model-decisions");
const { extractImplementationRecords } = require("./extract-data-model-implementation-records");

const DEFAULT_ROOT = path.resolve(__dirname, "..");
const DEFAULT_DOC = path.join(DEFAULT_ROOT, "docs", "data-model-decisions.md");

function parseArgs(argv) {
  const options = {
    cwd: DEFAULT_ROOT,
    doc: DEFAULT_DOC,
    decisions: null,
    implementations: null,
  };

  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--cwd") {
      options.cwd = path.resolve(argv[++index]);
    } else if (arg === "--doc") {
      options.doc = path.resolve(argv[++index]);
    } else if (arg === "--decisions") {
      options.decisions = path.resolve(argv[++index]);
    } else if (arg === "--implementations") {
      options.implementations = path.resolve(argv[++index]);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }

  return options;
}

function normalizeText(value) {
  return String(value || "")
    .normalize("NFKC")
    .trim()
    .replace(/\s+/g, " ")
    .toLowerCase();
}

function normalizeAnchor(value) {
  const normalized = normalizeText(value);
  return normalized.startsWith("#") ? normalized : `#${normalized}`;
}

function stableJson(value) {
  if (Array.isArray(value)) {
    return `[${value.map((entry) => stableJson(entry)).join(",")}]`;
  }

  if (value && typeof value === "object") {
    return `{${Object.keys(value)
      .sort()
      .map((key) => `${JSON.stringify(key)}:${stableJson(value[key])}`)
      .join(",")}}`;
  }

  return JSON.stringify(value);
}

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

function normalizeValidationStatus(status) {
  const normalizedStatus = normalizeText(status);
  if (normalizedStatus === "passed" || normalizedStatus === "pass") {
    return "passed";
  }

  if (
    normalizedStatus === "incomplete" ||
    normalizedStatus === "skipped" ||
    normalizedStatus === "skip" ||
    normalizedStatus === "not run" ||
    normalizedStatus === "not_run"
  ) {
    return "incomplete";
  }

  if (normalizedStatus === "blocked") {
    return "blocked";
  }

  if (normalizedStatus === "failed" || normalizedStatus === "fail") {
    return "failed";
  }

  return normalizedStatus || "unknown";
}

function inferSkippedPrerequisite(result = {}) {
  const evidence = normalizeText(
    [
      result.incompleteReason,
      result.skippedReason,
      result.prerequisite,
      result.blockerReason,
      result.failureSignature,
      result.summary,
      result.stderr,
      result.stdout,
      result.error,
    ].join(" ")
  );

  if (!evidence) return null;

  const skippedPrerequisitePatterns = [
    /\b(skipped|skip|not run|did not run|was not run)\b.*\b(prerequisite|precondition|previous step|prior step|dependency)\b/,
    /\b(prerequisite|precondition|previous step|prior step|dependency)\b.*\b(skipped|failed|did not pass|not satisfied|not met)\b/,
  ];

  return skippedPrerequisitePatterns.some((pattern) => pattern.test(evidence))
    ? "skipped_prerequisite"
    : null;
}

function inferValidationBlocker(result = {}) {
  const evidence = normalizeText(
    [
      result.blockerReason,
      result.failureSignature,
      result.summary,
      result.stderr,
      result.stdout,
      result.error,
    ].join(" ")
  );

  if (!evidence) return null;

  const blockerPatterns = [
    {
      category: "missing_dependencies",
      pattern:
        /\b(cannot find module|module not found|no such module|could not resolve package|failed to resolve|github\.com could not resolve|missing dependenc)/,
    },
    {
      category: "unavailable_services",
      pattern:
        /\b(coresimulatorservice|simulator service|emulator|listen eperm|port binding|service unavailable|connection refused)\b/,
    },
    {
      category: "permissions",
      pattern:
        /\b(operation not permitted|permission denied|unwritable|sandbox_apply|eacces|eperm|security access)\b/,
    },
  ];

  return blockerPatterns.find(({ pattern }) => pattern.test(evidence))?.category || null;
}

function classifyValidationAttempt(result = {}, options = {}) {
  const skippedPrerequisite =
    options.skippedPrerequisite ||
    (normalizeValidationStatus(result.status) === "incomplete" ? "skipped_prerequisite" : null) ||
    inferSkippedPrerequisite(result);

  if (skippedPrerequisite) {
    return {
      ...result,
      status: "incomplete",
      failureRelationship: "incomplete",
      incompleteCategory: skippedPrerequisite,
    };
  }

  const blockerCategory =
    options.blockerCategory ||
    (options.environmentBlocker ? "environment/tooling" : null) ||
    inferValidationBlocker(result);

  if (blockerCategory || normalizeValidationStatus(result.status) === "blocked") {
    return {
      ...result,
      status: "blocked",
      failureRelationship: "blocked",
      blockerCategory: blockerCategory || "blocked",
    };
  }

  return {
    ...result,
    status: normalizeValidationStatus(result.status),
    failureRelationship: classifyValidationFailureRelationship({
      status: result.status,
      relatedDataModelEvidence: options.relatedDataModelEvidence || [],
      environmentBlocker: options.environmentBlocker || false,
      existingFailure: options.existingFailure || false,
      currentResult: result,
      baselineResult: options.baselineResult || null,
    }),
  };
}

function validationFailureSignature(result = {}) {
  return [
    normalizeText(result.command),
    normalizeValidationStatus(result.status),
    normalizeText(result.failureSignature || result.summary || result.stderr || result.stdout),
  ].join("|");
}

function isExistingBaselineFailure(currentResult = {}, baselineResult = null) {
  if (!baselineResult) return false;

  const currentStatus = normalizeValidationStatus(currentResult.status);
  const baselineStatus = normalizeValidationStatus(baselineResult.status);
  if (currentStatus !== "failed" || baselineStatus !== "failed") {
    return false;
  }

  return validationFailureSignature(currentResult) === validationFailureSignature(baselineResult);
}

function classifyValidationFailureRelationship({
  status,
  relatedDataModelEvidence = [],
  environmentBlocker = false,
  existingFailure = false,
  currentResult = null,
  baselineResult = null,
} = {}) {
  const normalizedStatus = normalizeValidationStatus(status || currentResult?.status);
  if (normalizedStatus === "passed") {
    return "pass";
  }

  if (normalizedStatus === "incomplete") {
    return "incomplete";
  }

  if (environmentBlocker) {
    return "environment/tooling";
  }

  if (isExistingBaselineFailure(currentResult || { status }, baselineResult)) {
    return "unrelated/existing";
  }

  if (relatedDataModelEvidence.length > 0) {
    return "directly_related";
  }

  if (existingFailure) {
    return "unrelated/existing";
  }

  return "needs_review";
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

function loadJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, "utf8"));
}

function compareFromOptions(options = {}) {
  const parsed = options.decisions
    ? loadJson(options.decisions)
    : parseFile(options.doc || DEFAULT_DOC);
  const extracted = options.implementations
    ? loadJson(options.implementations)
    : extractImplementationRecords({
        cwd: options.cwd || DEFAULT_ROOT,
        doc: options.doc || DEFAULT_DOC,
        parsed,
      });

  return compareDataModelRecords({
    decisionRecords: parsed.decisionRecords,
    implementationRecords: extracted.implementationRecords,
  });
}

if (require.main === module) {
  process.stdout.write(`${JSON.stringify(compareFromOptions(parseArgs(process.argv.slice(2))), null, 2)}\n`);
}

module.exports = {
  classifyValidationAttempt,
  classifyValidationFailureRelationship,
  compareDataModelRecords,
  compareFromOptions,
  collectMismatchedFields,
  createStableWorklistItemId,
  decisionEquivalent,
  hasIncompleteDocumentationEvidence,
  hasIncompleteCodeEvidence,
  inferSkippedPrerequisite,
  inferValidationBlocker,
  isExistingBaselineFailure,
  isDocumentedExclusion,
  normalizeAnchor,
  normalizeText,
  normalizeValidationStatus,
  resolveCurrentCodeState,
  resolveDecisionSummary,
  validationFailureSignature,
};
