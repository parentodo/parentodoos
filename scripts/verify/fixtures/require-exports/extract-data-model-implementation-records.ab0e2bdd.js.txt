#!/usr/bin/env node
"use strict";

const crypto = require("crypto");
const fs = require("fs");
const path = require("path");
const { parseFile } = require("./parse-data-model-decisions");
const {
  discoverDataModelFiles,
  listGitTrackedFiles,
} = require("./discover-data-model-code-files");

const DEFAULT_ROOT = path.resolve(__dirname, "../..");
const DEFAULT_DOC = path.join(DEFAULT_ROOT, "docs", "data-model-decisions.md");

const STOP_TERMS = new Set([
  "case",
  "class",
  "enum",
  "false",
  "func",
  "let",
  "nil",
  "return",
  "struct",
  "true",
  "var",
  "with",
]);

function parseArgs(argv) {
  const options = {
    cwd: DEFAULT_ROOT,
    doc: DEFAULT_DOC,
    out: null,
  };

  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--cwd") {
      options.cwd = path.resolve(argv[++index]);
    } else if (arg === "--doc") {
      options.doc = path.resolve(argv[++index]);
    } else if (arg === "--out") {
      options.out = path.resolve(argv[++index]);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }

  return options;
}

function normalizeGitPath(filePath) {
  return filePath.split(path.sep).join("/");
}

function sha256(content) {
  return crypto.createHash("sha256").update(content).digest("hex");
}

function extractTerms(markdown) {
  const terms = new Set();
  const identifierPattern = /`([^`]+)`|\b[A-Za-z][A-Za-z0-9_]{2,}\b/g;
  let match;

  while ((match = identifierPattern.exec(markdown)) !== null) {
    const raw = (match[1] || match[0]).trim();
    if (raw.includes(" ")) continue;

    const normalized = raw.replace(/[(){}[\],:;]+$/g, "");
    if (normalized.length < 3) continue;
    if (STOP_TERMS.has(normalized)) continue;
    if (/^[0-9]+$/.test(normalized)) continue;
    if (!match[1] && !/[A-Z_]/.test(normalized)) continue;

    terms.add(normalized);
  }

  return [...terms].sort((a, b) => a.localeCompare(b));
}

function readTrackedDataModelCode({
  cwd = DEFAULT_ROOT,
  trackedFiles = listGitTrackedFiles(cwd),
  readFile = (filePath) => fs.readFileSync(path.join(cwd, filePath), "utf8"),
} = {}) {
  const normalizedTrackedFiles = trackedFiles.map(normalizeGitPath);
  const discovered = discoverDataModelFiles({
    cwd,
    trackedFiles: normalizedTrackedFiles,
    readFile,
  });

  return discovered.map((file) => {
    let content = "";
    let contentHash = null;
    try {
      content = readFile(file.path);
      contentHash = sha256(content);
    } catch (error) {
      content = "";
      contentHash = `read-error:${error.code || error.message}`;
    }

    return {
      ...file,
      content,
      contentHash,
    };
  });
}

function findTermMatches(content, terms) {
  const lowerContent = content.toLowerCase();
  return terms
    .filter((term) => lowerContent.includes(term.toLowerCase()))
    .slice(0, 20);
}

function buildImplementationRecords({
  parsed,
  cwd = DEFAULT_ROOT,
  trackedFiles = listGitTrackedFiles(cwd),
  readFile = (filePath) => fs.readFileSync(path.join(cwd, filePath), "utf8"),
} = {}) {
  const normalizedTrackedFiles = trackedFiles.map(normalizeGitPath);
  const codeFiles = readTrackedDataModelCode({
    cwd,
    trackedFiles: normalizedTrackedFiles,
    readFile,
  });

  const records = parsed.decisionRecords.map((decision) => {
    const decisionTerms = extractTerms(
      [
        decision.title,
        decision.decision,
        decision.dataModel,
        decision.rawMarkdown,
      ].join("\n")
    );

    const evidence = codeFiles
      .map((file) => {
        const matchedTerms = findTermMatches(file.content, decisionTerms);
        return {
          path: file.path,
          contentHash: file.contentHash,
          reasons: file.reasons,
          matchedTerms,
        };
      })
      .filter((file) => file.matchedTerms.length > 0)
      .sort((a, b) => {
        const matchDelta = b.matchedTerms.length - a.matchedTerms.length;
        return matchDelta || a.path.localeCompare(b.path);
      });

    return {
      id: decision.id,
      decisionItem: decision.title,
      source: {
        path: parsed.source,
        line: decision.line,
        anchor: decision.anchor,
      },
      expectedBehaviorSource: decision.decision,
      dataModelSource: decision.dataModel,
      implementationTerms: decisionTerms,
      codeState: {
        trackedCodeFilesScanned: codeFiles.length,
        evidenceFileCount: evidence.length,
        summary: evidence.length > 0
          ? `Found tracked working-tree code evidence in ${evidence.length} data-model file(s).`
          : "No direct tracked code evidence found in discovered data-model files.",
      },
      implementationEvidence: evidence,
    };
  });

  return {
    schemaVersion: 1,
    generatedAt: new Date().toISOString(),
    source: parsed.source,
    comparisonScope: {
      cwd,
      trackedFileCount: normalizedTrackedFiles.length,
      trackedWorkingTree: true,
      untrackedFilesExcluded: true,
    },
    dataModelCodeFiles: codeFiles.map(({ content, ...file }) => file),
    implementationRecords: records,
  };
}

function extractImplementationRecords(options = {}) {
  const cwd = options.cwd || DEFAULT_ROOT;
  const doc = options.doc || DEFAULT_DOC;
  const parsed = options.parsed || parseFile(doc);

  return buildImplementationRecords({
    parsed,
    cwd,
    trackedFiles: options.trackedFiles,
    readFile: options.readFile,
  });
}

if (require.main === module) {
  const options = parseArgs(process.argv.slice(2));
  const output = `${JSON.stringify(extractImplementationRecords(options), null, 2)}\n`;

  if (options.out) {
    fs.writeFileSync(options.out, output);
  } else {
    process.stdout.write(output);
  }
}

module.exports = {
  buildImplementationRecords,
  extractImplementationRecords,
  extractTerms,
  readTrackedDataModelCode,
};
