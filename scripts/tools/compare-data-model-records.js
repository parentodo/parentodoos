#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { normalizeText, normalizeAnchor, stableJson } = require("./compare-records-normalize");
const {
  resolveDecisionSummary,
  resolveCurrentCodeState,
  createStableWorklistItemId,
  decisionEquivalent,
  collectMismatchedFields,
  hasIncompleteCodeEvidence,
  hasIncompleteDocumentationEvidence,
  isDocumentedExclusion,
  compareDataModelRecords,
} = require("./compare-records-comparison");
const {
  normalizeValidationStatus,
  inferSkippedPrerequisite,
  inferValidationBlocker,
  classifyValidationAttempt,
  validationFailureSignature,
  isExistingBaselineFailure,
  classifyValidationFailureRelationship,
} = require("./compare-records-validation");
const { parseFile } = require("./parse-data-model-decisions");
const { extractImplementationRecords } = require("./extract-data-model-implementation-records");

const DEFAULT_ROOT = path.resolve(__dirname, "../..");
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
