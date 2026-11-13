#!/usr/bin/env node
"use strict";

const assert = require("assert");
const { parseDataModelDecisions } = require("./parse-data-model-decisions");
const {
  extractImplementationRecords,
  extractTerms,
} = require("./extract-data-model-implementation-records");

const terms = extractTerms("`ShiftIntent` uses DateComponents, but struct/case keywords are ignored.");
assert.ok(terms.includes("ShiftIntent"));
assert.ok(terms.includes("DateComponents"));
assert.strictEqual(terms.includes("struct"), false);
assert.strictEqual(terms.includes("case"), false);
assert.strictEqual(terms.includes("uses"), false);

const markdown = `
# Fixture

> 작성일: 2026-04-22

## 2. 주요 결정 사항 (확정된 결정만)

### 2.1. ShiftIntent 편집 모델 (항목 A~D)

#### 결정

\`\`\`swift
enum ShiftIntent {
    case relativeOffset(DateComponents)
}
\`\`\`

#### 데이터 모델

\`Todo.shiftIntent\` stores \`DateComponents\`.

### 2.2. Activity Log

#### 결정

\`TodoActivity\` entries use \`created_at\`.

#### 데이터 모델

\`activities\` collection.

## 3. Other
`;

const parsed = parseDataModelDecisions(markdown);
const trackedFiles = [
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
  "parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift",
];
const contents = {
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift": `
    enum ShiftIntent {
      case relativeOffset(DateComponents)
    }
    struct TodoActivity { let createdAt: Date }
  `,
  "parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift": `
    final class TodoRepository {
      let db = Firestore.firestore()
      func fetchTodos() {}
    }
  `,
  "scratch/UntrackedModel.swift": `
    struct TodoActivity { let created_at: Date }
  `,
};

const extracted = extractImplementationRecords({
  cwd: "/fixture",
  parsed,
  trackedFiles,
  readFile: (filePath) => contents[filePath] || "",
});

assert.strictEqual(extracted.schemaVersion, 1);
assert.strictEqual(extracted.comparisonScope.trackedWorkingTree, true);
assert.strictEqual(extracted.comparisonScope.untrackedFilesExcluded, true);
assert.strictEqual(extracted.comparisonScope.trackedFileCount, 2);
assert.strictEqual(extracted.implementationRecords.length, 2);

const shiftIntent = extracted.implementationRecords.find((record) => record.id === "2.1");
assert.ok(shiftIntent);
assert.strictEqual(shiftIntent.decisionItem, "ShiftIntent 편집 모델 (항목 A~D)");
assert.ok(shiftIntent.codeState.evidenceFileCount >= 1);
assert.ok(
  shiftIntent.implementationEvidence.some((file) =>
    file.path === "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift"
  )
);
const shiftPolicyEvidence = shiftIntent.implementationEvidence.find((file) =>
  file.path === "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift"
);
assert.ok(shiftPolicyEvidence.matchedTerms.includes("ShiftIntent"));
assert.ok(shiftPolicyEvidence.matchedTerms.includes("DateComponents"));

const allEvidencePaths = extracted.implementationRecords.flatMap((record) =>
  record.implementationEvidence.map((file) => file.path)
);
assert.strictEqual(allEvidencePaths.includes("scratch/UntrackedModel.swift"), false);

const codeFile = extracted.dataModelCodeFiles.find((file) =>
  file.path.endsWith("DataModelPolicy.swift")
);
assert.ok(codeFile.contentHash);
assert.strictEqual(Object.hasOwn(codeFile, "content"), false);

console.log(
  `Extracted ${extracted.implementationRecords.length} implementation records from tracked fixture code.`
);
