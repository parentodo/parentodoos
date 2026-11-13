#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");

const DEFAULT_ROOT = path.resolve(__dirname, "../..");
const DEFAULT_REPORT = path.join(
  DEFAULT_ROOT,
  "docs",
  "data-model-implementation-gap-report.md"
);

const COVERAGE_OUTCOMES = [
  {
    sectionTitle: "No-Gap Coverage",
    nextSectionTitle: "Must-Implement Gaps",
    idPrefix: "NG",
    classification: "completed_no_gap",
    issueRequired: false,
  },
  {
    sectionTitle: "Must-Implement Gaps",
    nextSectionTitle: "Excluded From Current Branch",
    idPrefix: "MI",
    classification: "must_implement",
    issueRequired: false,
  },
  {
    sectionTitle: "Excluded From Current Branch",
    nextSectionTitle: "Needs Review",
    idPrefix: "EX",
    classification: "excluded_from_current_branch",
    issueRequired: true,
  },
  {
    sectionTitle: "Needs Review",
    nextSectionTitle: "Excluded and Needs-Review Worklist",
    idPrefix: "NR",
    classification: "needs_review",
    issueRequired: true,
  },
];

const ACCEPTABLE_CLASSIFICATIONS = new Set(
  COVERAGE_OUTCOMES.map((outcome) => outcome.classification)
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

  return match.groups.body;
}

function parseMarkdownField(body, label) {
  const pattern = new RegExp(
    `^\\*\\*${escapeRegex(label)}:\\*\\*\\s*(?<value>[\\s\\S]*?)(?:\\n\\*\\*|\\n\\n|$)`,
    "m"
  );
  const match = body.match(pattern);
  return match?.groups?.value?.trim() || null;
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
  const match = fieldValue?.match(/`(?<reportLink>[^`]+)`/);
  return match?.groups?.reportLink || null;
}

function parseClassifications(body) {
  const fieldValue = parseMarkdownField(body, "Classification");
  if (!fieldValue) {
    return {
      fieldPresent: false,
      all: [],
      acceptable: [],
      invalid: [],
    };
  }

  const all = [...fieldValue.matchAll(/`(?<classification>[^`]+)`/g)].map(
    (match) => match.groups.classification
  );

  return {
    fieldPresent: true,
    all,
    acceptable: all.filter((classification) =>
      ACCEPTABLE_CLASSIFICATIONS.has(classification)
    ),
    invalid: all.filter(
      (classification) => !ACCEPTABLE_CLASSIFICATIONS.has(classification)
    ),
  };
}

function collectCoverageItems(markdown) {
  return COVERAGE_OUTCOMES.flatMap((outcome) => {
    const sectionBody = extractSection(
      markdown,
      outcome.sectionTitle,
      outcome.nextSectionTitle
    );
    const headingPattern = new RegExp(
      `^### (?<worklistId>${escapeRegex(outcome.idPrefix)}-\\d{2}) (?<title>.+)$`,
      "gm"
    );
    const headings = [...sectionBody.matchAll(headingPattern)];

    return headings.map((heading, index) => {
      const nextHeading = headings[index + 1];
      const bodyStart = heading.index + heading[0].length;
      const bodyEnd = nextHeading ? nextHeading.index : sectionBody.length;
      const body = sectionBody.slice(bodyStart, bodyEnd);

      return {
        expectedOutcome: outcome,
        sectionTitle: outcome.sectionTitle,
        worklistId: heading.groups.worklistId,
        decisionItem: heading.groups.title.trim(),
        body,
        coverageOutcome: parseClassifications(body),
        issueRequired: parseIssueRequired(body),
        reportLink: parseReportLink(body),
      };
    });
  });
}

function summarizeParsedCoverageOutcomes(coverageItems) {
  return COVERAGE_OUTCOMES.reduce((summary, outcome) => {
    summary[outcome.classification] = coverageItems.filter((item) => {
      return item.coverageOutcome.acceptable[0] === outcome.classification;
    }).length;
    return summary;
  }, {});
}

function validateCoverageOutcomes(markdown) {
  const coverageItems = collectCoverageItems(markdown);
  const errors = [];
  const ids = new Map();
  const reportLinks = new Map();

  for (const item of coverageItems) {
    const classificationMatches = item.coverageOutcome.acceptable;
    const duplicateId = ids.get(item.worklistId);
    const duplicateReportLink = item.reportLink ? reportLinks.get(item.reportLink) : null;

    if (item.coverageOutcome.invalid.length > 0) {
      errors.push(
        `${item.worklistId} has invalid coverage outcome(s): ${item.coverageOutcome.invalid.join(
          ", "
        )}.`
      );
    }

    if (!item.coverageOutcome.fieldPresent) {
      errors.push(`${item.worklistId} is missing a Classification coverage outcome.`);
    } else if (classificationMatches.length === 0) {
      const invalidOutcomes = item.coverageOutcome.invalid.join(", ") || "none";
      errors.push(
        `${item.worklistId} has no valid coverage outcome; invalid outcome(s): ${invalidOutcomes}.`
      );
    } else if (classificationMatches.length > 1) {
      errors.push(
        `${item.worklistId} has duplicate coverage outcomes: ${classificationMatches.join(
          ", "
        )}; expected exactly one.`
      );
    }

    if (classificationMatches[0] !== item.expectedOutcome.classification) {
      errors.push(
        `${item.worklistId} is in ${item.sectionTitle} with classification ${
          classificationMatches[0] || "missing"
        }, expected ${item.expectedOutcome.classification}.`
      );
    }

    if (item.issueRequired !== item.expectedOutcome.issueRequired) {
      errors.push(
        `${item.worklistId} issueRequired is ${String(
          item.issueRequired
        )}, expected ${String(item.expectedOutcome.issueRequired)}.`
      );
    }

    if (duplicateId) {
      errors.push(
        `${item.worklistId} appears in both ${duplicateId.sectionTitle} and ${item.sectionTitle}.`
      );
    } else {
      ids.set(item.worklistId, item);
    }

    if (item.reportLink && duplicateReportLink) {
      errors.push(
        `${item.worklistId} and ${duplicateReportLink.worklistId} share report link ${item.reportLink}.`
      );
    } else if (item.reportLink) {
      reportLinks.set(item.reportLink, item);
    }
  }

  if (errors.length > 0) {
    const error = new Error(`Invalid data-model coverage outcomes:\n- ${errors.join("\n- ")}`);
    error.validationErrors = errors;
    throw error;
  }

  return {
    coverageItems,
    summary: summarizeParsedCoverageOutcomes(coverageItems),
  };
}

function validateCoverageOutcomesFromFile(reportPath = DEFAULT_REPORT) {
  return validateCoverageOutcomes(fs.readFileSync(reportPath, "utf8"));
}

if (require.main === module) {
  const result = validateCoverageOutcomesFromFile(parseArgs(process.argv.slice(2)).report);
  process.stdout.write(`${JSON.stringify(result.summary, null, 2)}\n`);
}

module.exports = {
  collectCoverageItems,
  summarizeParsedCoverageOutcomes,
  validateCoverageOutcomes,
  validateCoverageOutcomesFromFile,
};
