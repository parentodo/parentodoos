#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");

const DEFAULT_DOC = path.join(__dirname, "..", "docs", "data-model-decisions.md");

function slugify(text) {
  return text
    .toLowerCase()
    .replace(/`([^`]+)`/g, "$1")
    .replace(/[^\p{L}\p{N}]+/gu, "-")
    .replace(/^-+|-+$/g, "");
}

function parseHeading(line) {
  const match = /^(#{1,6})\s+(.+?)\s*$/.exec(line);
  if (!match) return null;

  return {
    level: match[1].length,
    title: match[2].trim(),
  };
}

function parseDocumentMetadata(lines) {
  const metadata = {};

  for (const line of lines) {
    const match = /^>\s*([^:]+):\s*(.+)$/.exec(line);
    if (!match) continue;

    const key = match[1].trim();
    const value = match[2].trim();
    metadata[key] = value;
  }

  return metadata;
}

function parseDecisionTitle(title) {
  const match = /^(\d+\.\d+)\.\s+(.+)$/.exec(title);
  if (!match) return null;

  return {
    id: match[1],
    title: match[2].trim(),
  };
}

function blankRecord(parsedTitle, lineNumber) {
  const anchor = `#${parsedTitle.id.replace(".", "")}-${slugify(parsedTitle.title)}`;

  return {
    id: parsedTitle.id,
    title: parsedTitle.title,
    anchor,
    line: lineNumber,
    decision: "",
    dataModel: "",
    rationale: "",
    alternatives: "",
    discardedIdeas: "",
    subsections: [],
    rawMarkdown: "",
  };
}

function classifySubsection(title) {
  if (
    title.includes("결정")
    || title.includes("Client Invariants")
    || title.includes("시맨틱")
    || title.includes("처리")
  ) {
    return "decision";
  }
  if (title.includes("데이터 모델") || title.includes("최종 모델") || title.includes("모델")) {
    return "dataModel";
  }
  if (title.includes("근거")) {
    return "rationale";
  }
  if (title.includes("대안")) {
    return "alternatives";
  }
  if (title.includes("버려진") || title.includes("중간 논의")) {
    return "discardedIdeas";
  }
  return "decision";
}

function flushSubsection(record, subsection) {
  if (!record || !subsection) return;

  const body = subsection.body.join("\n").trim();
  record.subsections.push({
    title: subsection.title,
    line: subsection.line,
    kind: subsection.kind,
    markdown: body,
  });

  if (body.length === 0) return;

  record[subsection.kind] = record[subsection.kind]
    ? `${record[subsection.kind]}\n\n${body}`
    : body;
}

function flushRecord(records, record, subsection, recordBody) {
  if (!record) return;

  flushSubsection(record, subsection);
  record.rawMarkdown = recordBody.join("\n").trim();
  records.push(record);
}

function parseDataModelDecisions(markdown) {
  const lines = markdown.replace(/\r\n/g, "\n").split("\n");
  const metadata = parseDocumentMetadata(lines.slice(0, 20));
  const records = [];

  let inDecisions = false;
  let currentRecord = null;
  let currentSubsection = null;
  let recordBody = [];

  lines.forEach((line, index) => {
    const lineNumber = index + 1;
    const heading = parseHeading(line);

    if (heading?.level === 2) {
      if (heading.title.startsWith("2. ")) {
        inDecisions = true;
        return;
      }

      if (inDecisions) {
        flushRecord(records, currentRecord, currentSubsection, recordBody);
        inDecisions = false;
        currentRecord = null;
        currentSubsection = null;
        recordBody = [];
      }
    }

    if (!inDecisions) return;

    if (heading?.level === 3) {
      flushRecord(records, currentRecord, currentSubsection, recordBody);

      const parsedTitle = parseDecisionTitle(heading.title);
      currentRecord = parsedTitle ? blankRecord(parsedTitle, lineNumber) : null;
      currentSubsection = null;
      recordBody = currentRecord ? [line] : [];
      return;
    }

    if (!currentRecord) return;

    recordBody.push(line);

    if (heading?.level === 4) {
      flushSubsection(currentRecord, currentSubsection);
      currentSubsection = {
        title: heading.title,
        line: lineNumber,
        kind: classifySubsection(heading.title),
        body: [],
      };
      return;
    }

    if (currentSubsection) {
      currentSubsection.body.push(line);
    }
  });

  if (inDecisions) {
    flushRecord(records, currentRecord, currentSubsection, recordBody);
  }

  return {
    source: "docs/data-model-decisions.md",
    metadata,
    decisionRecords: records,
  };
}

function parseFile(filePath = DEFAULT_DOC) {
  return parseDataModelDecisions(fs.readFileSync(filePath, "utf8"));
}

if (require.main === module) {
  const filePath = process.argv[2] || DEFAULT_DOC;
  process.stdout.write(`${JSON.stringify(parseFile(filePath), null, 2)}\n`);
}

module.exports = {
  parseDataModelDecisions,
  parseFile,
};
