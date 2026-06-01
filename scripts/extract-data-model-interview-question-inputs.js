#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { collectCoverageItems } = require("./validate-data-model-coverage-outcomes");

const DEFAULT_ROOT = path.resolve(__dirname, "..");
const DEFAULT_REPORT = path.join(
  DEFAULT_ROOT,
  "docs",
  "data-model-implementation-gap-report.md"
);

function parseArgs(argv) {
  const options = {
    report: DEFAULT_REPORT,
  };

  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--report") {
      options.report = path.resolve(argv[++index]);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }

  return options;
}

function escapeRegex(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function parseMarkdownField(body, label) {
  const pattern = new RegExp(
    `^\\*\\*${escapeRegex(label)}:\\*\\*\\s*(?<value>[\\s\\S]*?)(?:\\n\\*\\*|\\n\\n|$)`,
    "m"
  );
  const match = body.match(pattern);
  return match?.groups?.value?.trim() || null;
}

function resolveClassification(item = {}) {
  if (typeof item.classification === "string") return item.classification;
  if (item.expectedOutcome?.classification) return item.expectedOutcome.classification;
  if (item.coverageOutcome?.acceptable?.length === 1) {
    return item.coverageOutcome.acceptable[0];
  }

  return null;
}

function selectMustImplementQuestionInputs(gapItems) {
  if (!Array.isArray(gapItems)) {
    throw new TypeError("gapItems must be an array.");
  }

  return gapItems
    .filter((item) => resolveClassification(item) === "must_implement")
    .map((item) => {
      const body = item.body || "";

      return {
        worklistId: item.worklistId,
        decisionItem: item.decisionItem || item.title,
        classification: "must_implement",
        priorityBasis: item.priorityBasis || parseMarkdownField(body, "Priority basis"),
        missingEvidence: item.missingEvidence || parseMarkdownField(body, "Missing evidence"),
        expectedBehavior: item.expectedBehavior || parseMarkdownField(body, "Expected behavior"),
        implementationScope:
          item.implementationScope || parseMarkdownField(body, "Implementation scope"),
        completionValidation:
          item.completionValidation || parseMarkdownField(body, "Completion validation"),
        reportLink: item.reportLink || parseMarkdownField(body, "Report link"),
      };
    });
}

function extractMustImplementQuestionInputs(markdown) {
  return selectMustImplementQuestionInputs(collectCoverageItems(markdown));
}

function extractMustImplementQuestionInputsFromFile(reportPath = DEFAULT_REPORT) {
  return extractMustImplementQuestionInputs(fs.readFileSync(reportPath, "utf8"));
}

if (require.main === module) {
  const options = parseArgs(process.argv.slice(2));
  const inputs = extractMustImplementQuestionInputsFromFile(options.report);
  process.stdout.write(`${JSON.stringify(inputs, null, 2)}\n`);
}

module.exports = {
  extractMustImplementQuestionInputs,
  extractMustImplementQuestionInputsFromFile,
  selectMustImplementQuestionInputs,
};
