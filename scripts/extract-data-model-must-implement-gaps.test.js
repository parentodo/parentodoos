#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {
  extractMustImplementGaps,
  extractMustImplementGapsFromFile,
  selectMustImplementGaps,
} = require("./extract-data-model-must-implement-gaps");
const { collectCoverageItems } = require("./validate-data-model-coverage-outcomes");

const phaseOneFixtureTailGaps = [
  ["MI-03", "Enforce hard-block interval rules"],
  ["MI-04", "Route overdue pending Todos"],
  ["MI-05", "Persist chain shifts transactionally"],
  ["MI-06", "Write Todo activity entries"],
  ["MI-07", "Read and write audit actors"],
  ["MI-08", "Complete soft-delete lifecycle"],
  ["MI-09", "Filter Guide-created Todos"],
  ["MI-10", "Migrate Guide versions"],
  ["MI-11", "Align Activity index"],
  ["MI-12", "Support extended subject labels"],
]
  .map(
    ([worklistId, title]) => `
### ${worklistId} ${title}

**Decision item:** ${title}.
**Classification:** \`must_implement\`.
**Code state:** ${title} is partially represented in code.
**Phase 1 implementation status:** ${title} has separate Phase 1 implementation status evidence.
**Missing evidence:** Phase 1 behavior lacks complete local extraction evidence.
**Expected behavior:** ${title} follows the Phase 1 data-model contract.
**Implementation scope:** Runtime, storage, validation, and tests.
**Implementation work:** Implement ${title} and block invalid saves before persistence.
**Completion validation:** Pass when targeted validation proves ${title}.
**Priority basis:** Phase 1 contract consistency.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#${worklistId.toLowerCase()}-${title
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-|-$/g, "")}\`
`
  )
  .join("");

const markdownFixture = `
# Data Model Implementation Gap Report

## No-Gap Coverage

### NG-01 Existing policy shape

**Decision item:** Policy already exists.
**Classification:** \`completed_no_gap\`.
**Code state:** Existing code covers this item.
**Expected behavior:** Existing behavior stays valid.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#ng-01-existing-policy-shape\`

## Must-Implement Gaps

### MI-01 Remove legacy Todo fields

**Decision item:** Remove legacy Todo fields.
**Classification:** \`must_implement\`.
**Code state:** Runtime still exposes legacy fields.
**Phase 1 implementation status:** Runtime legacy-field removal is implemented separately from the Code state evidence.
**Missing evidence:** Persistence rejects fields but runtime still reads them.
**Expected behavior:** Runtime Todo surfaces use Phase 1 concepts only.
**Implementation scope:** Todo repositories, projections, view models, tests.
**Implementation work:** Remove legacy fields and block invalid saves before persistence.
Continue the same implementation field across multiple lines so extraction preserves
the complete report handoff text.
**Completion validation:** Pass when repo-wide search shows no runtime reads.
**Priority basis:** high user/data-contract impact.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#mi-01-remove-legacy-todo-fields\`

### MI-02 DateComponents-native shifts

**Decision item:** DateComponents-native shifts.
**Classification:** \`must_implement\`.
**Code state:** Shift engine remains day-only.
**Phase 1 implementation status:** DateComponents shift implementation status is separate from the Code state evidence.
**Missing evidence:** DateComponents semantics are not behaviorally enforced.
**Expected behavior:** Shifts accept DateComponents.
**Implementation scope:** ScheduleShiftService, FamilyDataStore, tests.
**Implementation work:** Change shift APIs to DateComponents.
**Completion validation:** Pass when DateComponents tests prove single apply.
**Priority basis:** high scheduling correctness impact.
**Issue required:** no.
**Report link:** \`docs/data-model-implementation-gap-report.md#mi-02-datecomponents-native-shifts\`

${phaseOneFixtureTailGaps}
## Excluded From Current Branch

### EX-01 Backend cleanup

**Decision item:** Backend cleanup.
**Classification:** \`excluded_from_current_branch\`.
**Code state:** Cleanup is outside this branch.
**Expected behavior:** Cleanup runs later.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#ex-01-backend-cleanup\`

## Needs Review

### NR-01 Admin deletion

**Decision item:** Admin deletion.
**Classification:** \`needs_review\`.
**Code state:** Product ownership is unclear.
**Expected behavior:** Product decision records the behavior.
**Issue required:** yes.
**Report link:** \`docs/data-model-implementation-gap-report.md#nr-01-admin-deletion\`

## Excluded and Needs-Review Worklist
`;

const fixtureGaps = extractMustImplementGaps(markdownFixture);

assert.deepStrictEqual(
  fixtureGaps.map((item) => item.worklistId),
  [
    "MI-01",
    "MI-02",
    "MI-03",
    "MI-04",
    "MI-05",
    "MI-06",
    "MI-07",
    "MI-08",
    "MI-09",
    "MI-10",
    "MI-11",
    "MI-12",
  ],
  "Markdown extraction must return exactly the 12 Phase 1 MI items from the source fixture."
);
assert.strictEqual(
  fixtureGaps.length,
  12,
  "Phase 1 source fixture must extract exactly 12 must-implement gaps."
);
assert(
  fixtureGaps.every(
    (item) =>
      item.classification === "must_implement" &&
      item.issueRequired === false &&
      item.reportLink?.startsWith("docs/data-model-implementation-gap-report.md#mi-")
  ),
  "Markdown-extracted MI items must preserve classification, issue, and report-link metadata."
);
assert(
  fixtureGaps[0].implementationWork.includes(
    "Continue the same implementation field across multiple lines"
  ),
  "Markdown extraction must preserve multi-line implementation handoff fields."
);

const mi07FixtureGap = fixtureGaps.find((item) => item.worklistId === "MI-07");
assert.strictEqual(
  mi07FixtureGap.codeState,
  "Read and write audit actors is partially represented in code.",
  "MI-07 extraction must preserve the existing Code state value."
);
assert.strictEqual(
  mi07FixtureGap.phaseOneImplementationStatus,
  "Read and write audit actors has separate Phase 1 implementation status evidence.",
  "MI-07 extraction must expose Phase 1 implementation status as a separate field."
);
assert.notStrictEqual(
  mi07FixtureGap.codeState,
  mi07FixtureGap.phaseOneImplementationStatus,
  "MI-07 Phase 1 implementation status must not overwrite Code state during extraction."
);

const misclassifiedMustImplementSectionFixture = markdownFixture.replace(
  "**Classification:** `must_implement`.",
  "**Classification:** `needs_review`."
);
const misclassifiedFixtureGaps = extractMustImplementGaps(
  misclassifiedMustImplementSectionFixture
);

assert.deepStrictEqual(
  misclassifiedFixtureGaps.map((item) => item.worklistId),
  [
    "MI-02",
    "MI-03",
    "MI-04",
    "MI-05",
    "MI-06",
    "MI-07",
    "MI-08",
    "MI-09",
    "MI-10",
    "MI-11",
    "MI-12",
  ],
  "Markdown extraction must classify MI-section items from the explicit Classification field, not section position alone."
);

const mixedGapItems = [
  {
    worklistId: "MI-01",
    decisionItem: "Remove legacy Todo fields",
    expectedOutcome: {
      classification: "must_implement",
    },
    issueRequired: false,
    reportLink:
      "docs/data-model-implementation-gap-report.md#mi-01-remove-legacy-todo-fields",
    body: `
**Code state:** Runtime still exposes legacy fields.
**Missing evidence:** Persistence rejects fields but runtime still reads them.
**Expected behavior:** Runtime Todo surfaces use Phase 1 concepts only.
**Implementation scope:** Todo repositories, projections, view models, tests.
**Implementation work:** Remove legacy fields.
**Completion validation:** Pass when repo-wide search shows no runtime reads.
**Priority basis:** high user/data-contract impact.
`,
  },
  {
    worklistId: "EX-01",
    decisionItem: "Backend lifecycle cleanup",
    expectedOutcome: {
      classification: "excluded_from_current_branch",
    },
    issueRequired: true,
  },
  {
    worklistId: "NR-01",
    decisionItem: "Destructive family deletion behavior",
    coverageOutcome: {
      acceptable: ["needs_review"],
    },
    issueRequired: true,
  },
  {
    worklistId: "MI-02",
    decisionItem: "DateComponents-native shifts",
    classification: "must_implement",
    codeState: "Shift engine remains day-only.",
    phaseOneImplementationStatus:
      "DateComponents shift implementation status is recorded separately.",
    missingEvidence: "DateComponents semantics are not behaviorally enforced.",
    expectedBehavior: "Shifts accept DateComponents.",
    implementationScope: "ScheduleShiftService, FamilyDataStore, tests.",
    implementationWork: "Change shift APIs to DateComponents.",
    completionValidation: "Pass when DateComponents tests prove single apply.",
    priorityBasis: "high scheduling correctness impact",
    issueRequired: false,
    reportLink:
      "docs/data-model-implementation-gap-report.md#mi-02-datecomponents-native-shifts",
  },
];

const selectedGaps = selectMustImplementGaps(mixedGapItems);

assert.deepStrictEqual(
  selectedGaps.map((item) => item.worklistId),
  ["MI-01", "MI-02"],
  "Must-implement selection must include only MI gaps."
);
assert(
  selectedGaps.every((item) => item.classification === "must_implement"),
  "Every selected gap must preserve the must_implement classification."
);
assert(
  selectedGaps.every((item) => item.issueRequired === false),
  "Must-implement gaps must not require GitHub issue creation."
);
assert(
  selectedGaps.every(
    (item) => !item.worklistId.startsWith("EX") && !item.worklistId.startsWith("NR")
  ),
  "Excluded and needs-review gaps must be filtered out."
);
assert(
  selectedGaps.every(
    (item) =>
      item.decisionItem &&
      item.codeState &&
      item.missingEvidence &&
      item.expectedBehavior &&
      item.implementationScope &&
      item.implementationWork &&
      item.completionValidation &&
      item.priorityBasis &&
      item.reportLink
  ),
  "Selected must-implement gaps must carry the fields needed for implementation handoff."
);
assert.throws(() => selectMustImplementGaps(null), /gapItems must be an array/);

const reportPath = path.resolve(
  __dirname,
  "..",
  "docs",
  "data-model-implementation-gap-report.md"
);

if (fs.existsSync(reportPath)) {
  const reportGaps = extractMustImplementGapsFromFile(reportPath);
  const reportCoverageItems = collectCoverageItems(
    fs.readFileSync(reportPath, "utf8")
  );
  const explicitMustImplementIds = reportCoverageItems
    .filter(
      (item) =>
        item.coverageOutcome.acceptable.length === 1 &&
        item.coverageOutcome.acceptable[0] === "must_implement"
    )
    .map((item) => item.worklistId);

  assert.strictEqual(
    reportGaps.length,
    12,
    "Live report must expose one selected gap for each must-implement item."
  );
  assert.deepStrictEqual(
    reportGaps.map((item) => item.worklistId),
    [
      "MI-01",
      "MI-02",
      "MI-03",
      "MI-04",
      "MI-05",
      "MI-06",
      "MI-07",
      "MI-08",
      "MI-09",
      "MI-10",
      "MI-11",
      "MI-12",
    ]
  );
  assert(
    reportGaps.every(
      (item) =>
        item.classification === "must_implement" &&
        item.issueRequired === false &&
        !item.worklistId.startsWith("EX") &&
        !item.worklistId.startsWith("NR")
    ),
    "Live report selection must filter out excluded and needs-review gaps."
  );
  assert.deepStrictEqual(
    reportGaps.map((item) => item.worklistId),
    explicitMustImplementIds,
    "Live report extraction must match the items explicitly classified as must_implement."
  );

  const liveMi07 = reportGaps.find((item) => item.worklistId === "MI-07");
  const liveMi07CoverageItem = reportCoverageItems.find(
    (item) => item.worklistId === "MI-07"
  );
  const liveMi07CodeState = liveMi07CoverageItem.body.match(
    /^\*\*Code state:\*\*\s*(?<value>[\s\S]*?)(?:\n\*\*|\n\n|$)/m
  )?.groups?.value?.trim();
  const liveMi07PhaseOneStatus = liveMi07CoverageItem.body.match(
    /^\*\*Phase 1 implementation status:\*\*\s*(?<value>[\s\S]*?)(?:\n\*\*|\n\n|$)/m
  )?.groups?.value?.trim();

  assert.strictEqual(
    liveMi07.codeState,
    liveMi07CodeState,
    "Live MI-07 extraction must preserve the report Code state text without mutation."
  );
  assert.strictEqual(
    liveMi07.phaseOneImplementationStatus,
    liveMi07PhaseOneStatus,
    "Live MI-07 extraction must parse Phase 1 implementation status separately."
  );
  assert.notStrictEqual(
    liveMi07.codeState,
    liveMi07.phaseOneImplementationStatus,
    "Live MI-07 Phase 1 implementation status must not overwrite extracted Code state."
  );
}

console.log(
  "Selected only must-implement data-model gaps from the report and filtered out excluded/needs-review gaps."
);
