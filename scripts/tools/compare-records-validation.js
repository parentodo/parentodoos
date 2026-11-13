"use strict";
const { normalizeText } = require("./compare-records-normalize");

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

module.exports = {
  normalizeValidationStatus,
  inferSkippedPrerequisite,
  inferValidationBlocker,
  classifyValidationAttempt,
  validationFailureSignature,
  isExistingBaselineFailure,
  classifyValidationFailureRelationship,
};
