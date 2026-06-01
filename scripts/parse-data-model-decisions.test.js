#!/usr/bin/env node
"use strict";

const assert = require("assert");
const { parseFile } = require("./parse-data-model-decisions");

const parsed = parseFile();
const records = parsed.decisionRecords;

assert.strictEqual(parsed.source, "docs/data-model-decisions.md");
assert.strictEqual(parsed.metadata["작성일"], "2026-04-22");
assert.strictEqual(records.length, 7);
assert.deepStrictEqual(records.map((record) => record.id), [
  "2.1",
  "2.2",
  "2.3",
  "2.4",
  "2.5",
  "2.6",
  "2.7",
]);

const shiftIntent = records[0];
assert.strictEqual(shiftIntent.title, "ShiftIntent 편집 모델 (항목 A~D)");
assert.ok(shiftIntent.anchor.startsWith("#21-shiftintent"));
assert.ok(shiftIntent.decision.includes("enum ShiftIntent"));
assert.ok(shiftIntent.subsections.some((section) => section.title.includes("Client Invariants")));
assert.ok(shiftIntent.decision.includes("sortOrder"));
assert.ok(shiftIntent.rationale.includes("소스(rule/anchorOffset) + 의도(shiftIntent)"));
assert.ok(shiftIntent.alternatives.includes("relativeOffset(days: Int)"));

const familySync = records.find((record) => record.id === "2.4");
assert.ok(familySync);
assert.ok(familySync.dataModel.includes("Activity Log 구조"));
assert.ok(familySync.subsections.some((section) => section.title.includes("Transaction 시맨틱")));

const memberSupport = records.find((record) => record.id === "2.7");
assert.ok(memberSupport);
assert.ok(memberSupport.dataModel.includes("enum MemberRole"));
assert.ok(memberSupport.dataModel.includes("enum AnchorKind"));
assert.ok(memberSupport.dataModel.includes("enum SubjectKind"));
assert.ok(memberSupport.decision.includes("assigneeMemberId"));

for (const record of records) {
  assert.match(record.anchor, /^#[\p{L}\p{N}-]+$/u);
  assert.ok(record.line > 0, `${record.id} has source line`);
  assert.ok(record.rawMarkdown.startsWith(`### ${record.id}.`), `${record.id} keeps raw markdown`);
  assert.ok(record.subsections.length >= 2, `${record.id} has subsections`);
}

console.log(`Parsed ${records.length} data-model decision records.`);
