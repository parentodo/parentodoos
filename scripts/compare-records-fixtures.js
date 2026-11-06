"use strict";

const { parseDataModelDecisions } = require("./parse-data-model-decisions");
const { extractImplementationRecords } = require("./extract-data-model-implementation-records");

const markdown = `
# Fixture

> 작성일: 2026-04-22

## 2. 주요 결정 사항 (확정된 결정만)

### 2.1. ShiftIntent 편집 모델

#### 결정

\`ShiftIntent\` stores a parent edit as \`DateComponents\`.

#### 데이터 모델

\`Todo.shiftIntent\` persists the edit intent.

## 3. Other
`;

const parsed = parseDataModelDecisions(markdown);
const trackedFiles = [
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
];
const contents = {
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift": `
    enum ShiftIntent {
      case relativeOffset(DateComponents)
    }
  `,
};

const extracted = extractImplementationRecords({
  cwd: "/fixture",
  parsed,
  trackedFiles,
  readFile: (filePath) => contents[filePath] || "",
});

const decision = parsed.decisionRecords[0];
const implementation = extracted.implementationRecords[0];

module.exports = { markdown, parsed, trackedFiles, contents, extracted, decision, implementation };
