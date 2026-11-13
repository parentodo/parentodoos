#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");

const repoRoot = path.resolve(__dirname, "../..");
const reportPath = path.join(repoRoot, "docs", "data-model-implementation-gap-report.md");
const report = fs.readFileSync(reportPath, "utf8");

function collectNoGapItems(markdown) {
  const sectionMatch = markdown.match(
    /^## No-Gap Coverage\s*$\n(?<body>[\s\S]*?)^## Must-Implement Gaps\s*$/m
  );
  assert(sectionMatch?.groups?.body, "Report must contain a No-Gap Coverage section.");

  const headingPattern = /^### (?<id>NG-\d{2}) (?<title>.+)$/gm;
  const headings = [...sectionMatch.groups.body.matchAll(headingPattern)];

  return headings.map((heading, index) => {
    const nextHeading = headings[index + 1];
    const bodyStart = heading.index + heading[0].length;
    const bodyEnd = nextHeading ? nextHeading.index : sectionMatch.groups.body.length;

    return {
      id: heading.groups.id,
      title: heading.groups.title.trim(),
      body: sectionMatch.groups.body.slice(bodyStart, bodyEnd),
    };
  });
}

function parseField(body, label) {
  const escapedLabel = label.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = body.match(
    new RegExp(`^\\*\\*${escapedLabel}:\\*\\*\\s*(?<value>[\\s\\S]*?)(?:\\n\\*\\*|\\n\\n|$)`, "m")
  );

  return match?.groups?.value?.trim() || null;
}

const noGapItems = collectNoGapItems(report);

assert.strictEqual(
  noGapItems.length,
  10,
  `Expected 10 NG no-gap report items, found ${noGapItems.length}.`
);

const expectedIds = Array.from({ length: 10 }, (_, index) =>
  `NG-${String(index + 1).padStart(2, "0")}`
);
assert.deepStrictEqual(
  noGapItems.map((item) => item.id),
  expectedIds,
  "No-gap report item ids must be stable and sequential."
);

const failures = noGapItems.flatMap((item) => {
  const itemFailures = [];
  const classification = parseField(item.body, "Classification");
  const codeState = parseField(item.body, "Code state");
  const expectedBehavior = parseField(item.body, "Expected behavior");
  const issueRequired = parseField(item.body, "Issue required");
  const reportLink = parseField(item.body, "Report link");

  if (classification !== "`completed_no_gap`.") {
    itemFailures.push(`${item.id} classification is ${classification || "missing"}.`);
  }

  if (!codeState) {
    itemFailures.push(`${item.id} is missing Code state.`);
  }

  if (!expectedBehavior) {
    itemFailures.push(`${item.id} is missing Expected behavior.`);
  }

  if (issueRequired !== "no.") {
    itemFailures.push(`${item.id} issue requirement is ${issueRequired || "missing"}.`);
  }

  if (!reportLink?.includes(`#${item.id.toLowerCase()}-`)) {
    itemFailures.push(`${item.id} report link is ${reportLink || "missing"}.`);
  }

  return itemFailures;
});

assert.deepStrictEqual(
  failures,
  [],
  `Invalid completed/no-gap report items:\n- ${failures.join("\n- ")}`
);

console.log(
  `Validated ${noGapItems.length} completed/no-gap report item classifications in ${path.relative(
    repoRoot,
    reportPath
  )}.`
);
