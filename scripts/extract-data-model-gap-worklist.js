#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");

const DEFAULT_ROOT = path.resolve(__dirname, "..");
const DEFAULT_REPORT = path.join(
  DEFAULT_ROOT,
  "docs",
  "data-model-implementation-gap-report.md"
);

const SECTION_CONFIGS = [
  {
    sectionTitle: "Excluded From Current Branch",
    nextSectionTitle: "Needs Review",
    idPrefix: "EX",
    expectedClassification: "excluded_from_current_branch",
  },
  {
    sectionTitle: "Needs Review",
    nextSectionTitle: "Excluded and Needs-Review Worklist",
    idPrefix: "NR",
    expectedClassification: "needs_review",
  },
];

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

function extractSection(markdown, sectionTitle, nextSectionTitle) {
  const pattern = new RegExp(
    `^## ${escapeRegex(sectionTitle)}\\s*$\\n(?<body>[\\s\\S]*?)^## ${escapeRegex(
      nextSectionTitle
    )}\\s*$`,
    "m"
  );
  const match = markdown.match(pattern);
  if (!match?.groups?.body) {
    throw new Error(`Report is missing section: ${sectionTitle}`);
  }

  return match.groups.body.trim();
}

function splitReportItems(sectionBody, idPrefix) {
  const headingPattern = new RegExp(
    `^### (?<worklistId>${escapeRegex(idPrefix)}-\\d{2}) (?<title>.+)$`,
    "gm"
  );
  const headings = [...sectionBody.matchAll(headingPattern)];

  return headings.map((heading, index) => {
    const nextHeading = headings[index + 1];
    const bodyStart = heading.index + heading[0].length;
    const bodyEnd = nextHeading ? nextHeading.index : sectionBody.length;

    return {
      worklistId: heading.groups.worklistId,
      decisionItem: heading.groups.title.trim(),
      body: sectionBody.slice(bodyStart, bodyEnd).trim(),
    };
  });
}

function parseMarkdownField(body, label) {
  const pattern = new RegExp(
    `^\\*\\*${escapeRegex(label)}:\\*\\*\\s*(?<value>[\\s\\S]*?)(?:\\n\\*\\*|\\n\\n|$)`,
    "m"
  );
  const match = body.match(pattern);
  if (!match?.groups?.value) return null;

  return match.groups.value
    .replace(/\n\*\*$/, "")
    .trim()
    .replace(/\s+$/g, "");
}

function parseClassification(body) {
  const fieldValue = parseMarkdownField(body, "Classification");
  const codeMatch = fieldValue?.match(/`(?<classification>[^`]+)`/);
  return codeMatch?.groups?.classification || null;
}

function parseIssueRequired(body) {
  const fieldValue = parseMarkdownField(body, "Issue required");
  if (!fieldValue) return null;
  if (/^yes\b/i.test(fieldValue)) return true;
  if (/^no\b/i.test(fieldValue)) return false;
  return null;
}

function parseReportLink(body) {
  const fieldValue = parseMarkdownField(body, "Report link");
  const codeMatch = fieldValue?.match(/`(?<reportLink>[^`]+)`/);
  return codeMatch?.groups?.reportLink || null;
}

function parseNarrativeItems(markdown) {
  return SECTION_CONFIGS.flatMap((config) => {
    const sectionBody = extractSection(
      markdown,
      config.sectionTitle,
      config.nextSectionTitle
    );

    return splitReportItems(sectionBody, config.idPrefix).map((item) => ({
      ...item,
      classification: parseClassification(item.body),
      expectedClassification: config.expectedClassification,
      issueRequired: parseIssueRequired(item.body),
      reportLink: parseReportLink(item.body),
    }));
  });
}

function parseJsonWorklist(markdown) {
  const match = markdown.match(
    /^## Excluded and Needs-Review Worklist\s*$[\s\S]*?```json\n(?<json>[\s\S]*?)\n```/m
  );
  if (!match?.groups?.json) {
    throw new Error("Report is missing the excluded/needs-review JSON worklist.");
  }

  const parsed = JSON.parse(match.groups.json);
  if (!Array.isArray(parsed)) {
    throw new Error("Excluded/needs-review JSON worklist must be an array.");
  }

  return parsed;
}

function validateExtractedItems({ narrativeItems, jsonWorklist }) {
  const errors = [];
  const jsonById = new Map(jsonWorklist.map((item) => [item.worklistId, item]));
  const narrativeById = new Map(narrativeItems.map((item) => [item.worklistId, item]));

  for (const item of narrativeItems) {
    const jsonItem = jsonById.get(item.worklistId);
    if (!jsonItem) {
      errors.push(`${item.worklistId} is present in report narrative but missing from JSON worklist.`);
      continue;
    }

    if (item.classification !== item.expectedClassification) {
      errors.push(
        `${item.worklistId} narrative classification is ${item.classification || "missing"}, expected ${item.expectedClassification}.`
      );
    }

    if (jsonItem.classification !== item.expectedClassification) {
      errors.push(
        `${item.worklistId} JSON classification is ${jsonItem.classification || "missing"}, expected ${item.expectedClassification}.`
      );
    }

    if (item.issueRequired !== true || jsonItem.issueRequired !== true) {
      errors.push(`${item.worklistId} must be marked issueRequired in narrative and JSON worklist.`);
    }

    if (item.reportLink && jsonItem.reportLink && item.reportLink !== jsonItem.reportLink) {
      errors.push(`${item.worklistId} report links differ between narrative and JSON worklist.`);
    }
  }

  for (const item of jsonWorklist) {
    if (!narrativeById.has(item.worklistId)) {
      errors.push(`${item.worklistId || "unknown item"} is present in JSON worklist but missing from report narrative.`);
    }
  }

  if (errors.length > 0) {
    const error = new Error(`Invalid excluded/needs-review worklist:\n- ${errors.join("\n- ")}`);
    error.validationErrors = errors;
    throw error;
  }
}

function extractExcludedAndNeedsReviewItems(markdown) {
  const narrativeItems = parseNarrativeItems(markdown);
  const jsonWorklist = parseJsonWorklist(markdown);

  validateExtractedItems({ narrativeItems, jsonWorklist });

  return {
    narrativeItems,
    worklistItems: jsonWorklist,
    excludedItems: jsonWorklist.filter(
      (item) => item.classification === "excluded_from_current_branch"
    ),
    needsReviewItems: jsonWorklist.filter((item) => item.classification === "needs_review"),
  };
}

function extractExcludedAndNeedsReviewItemsFromFile(reportPath = DEFAULT_REPORT) {
  return extractExcludedAndNeedsReviewItems(fs.readFileSync(reportPath, "utf8"));
}

if (require.main === module) {
  const options = parseArgs(process.argv.slice(2));
  const extracted = extractExcludedAndNeedsReviewItemsFromFile(options.report);
  process.stdout.write(`${JSON.stringify(extracted.worklistItems, null, 2)}\n`);
}

module.exports = {
  extractExcludedAndNeedsReviewItems,
  extractExcludedAndNeedsReviewItemsFromFile,
  parseJsonWorklist,
  parseNarrativeItems,
};
