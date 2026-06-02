#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");

const DEFAULT_ROOT = path.resolve(__dirname, "..");

const CODE_EXTENSIONS = new Set([
  ".swift",
  ".js",
  ".ts",
  ".tsx",
  ".jsx",
  ".rules",
  ".json",
]);

const EXCLUDED_PATH_PARTS = new Set([
  ".git",
  ".omx",
  ".serena",
  ".vscode",
  "node_modules",
  "docs",
  "designs",
  "scratch",
]);

const CONTEXT_PATH_PATTERNS = [
  /(^|\/)Parentodo\/Sources\/Models\//,
  /(^|\/)Parentodo\/Sources\/Repositories\//,
];

const STRONG_DATA_MODEL_PATH_PATTERNS = [
  /(^|\/)firestore\.rules$/,
  /(^|\/)firestore\.indexes\.json$/,
  /(^|\/)firebase\.rules-test\.json$/,
  /(^|\/)scripts\/(?:test-firestore-rules|seed-emulator-data)\.js$/,
];

const DATA_MODEL_CONTENT_PATTERNS = [
  /\b(?:struct|enum|class|final\s+class|protocol)\s+(?:Todo|Guide|Family|FamilyMember|Member|Anchor|AnchorRef|Subject|Schedule|ShiftIntent|Precision|TaskType|Briefing|ParentodoUser)\w*\b/,
  /\b(?:let|var)\s+(?:scheduleRule|anchorOffset|shiftIntent|sortOrder|subjectKind|anchorRef|guideVersion)\b/,
  /\bfunc\s+(?:encode|decode|resolve|fetch|create|update|delete)\w*(?:Todo|Guide|Family|Member|Schedule|Shift|Anchor)\w*\b/,
  /\bcollection\(["'](?:family|todos|members|guideSubscriptions|activityLog|guides)["']\)/,
  /\b(?:validTodo|validGuideTodo|guideSubscription|memberDoc|familyDoc|activity)\s*\(/,
  /match\s+\/(?:family|todos|members|guideSubscriptions|activityLog)\b/,
  /"collectionGroup"\s*:\s*"(?:todos|members|guideSubscriptions|activityLog)"/,
];

function normalizeGitPath(filePath) {
  return filePath.split(path.sep).join("/");
}

function listGitTrackedFiles(cwd = DEFAULT_ROOT) {
  const output = execFileSync("git", ["ls-files", "-z"], {
    cwd,
    encoding: "utf8",
  });

  return output.split("\0").filter(Boolean).map(normalizeGitPath);
}

function isCodeFile(filePath) {
  return CODE_EXTENSIONS.has(path.extname(filePath));
}

function isExcludedPath(filePath) {
  return normalizeGitPath(filePath)
    .split("/")
    .some((part) => EXCLUDED_PATH_PARTS.has(part));
}

function pathReasons(filePath) {
  return [
    ...STRONG_DATA_MODEL_PATH_PATTERNS
      .filter((pattern) => pattern.test(filePath))
      .map((pattern) => `path:${pattern.source}`),
    ...CONTEXT_PATH_PATTERNS
      .filter((pattern) => pattern.test(filePath))
      .map((pattern) => `context-path:${pattern.source}`),
  ];
}

function hasStrongPathMatch(filePath) {
  return STRONG_DATA_MODEL_PATH_PATTERNS
    .filter((pattern) => pattern.test(filePath))
    .length > 0;
}

function hasContextPathMatch(filePath) {
  return CONTEXT_PATH_PATTERNS
    .filter((pattern) => pattern.test(filePath))
    .length > 0;
}

function isPotentialDataModelLocation(filePath) {
  return hasStrongPathMatch(filePath) || hasContextPathMatch(filePath);
}

function contentReasons(content) {
  return DATA_MODEL_CONTENT_PATTERNS
    .filter((pattern) => pattern.test(content))
    .map((pattern) => `content:${pattern.source}`);
}

function extractMatchedTerms(content) {
  const terms = new Set();
  const termPattern = /\b(Todo|Guide|Family|FamilyMember|MemberRole|AnchorKind|AnchorRef|SubjectKind|ScheduleRule|ShiftIntent|Precision|TaskType|Firestore|guideSubscriptions|activityLog)\b/g;
  let match;

  while ((match = termPattern.exec(content)) !== null) {
    terms.add(match[1]);
  }

  return [...terms].sort();
}

function discoverDataModelFiles({
  cwd = DEFAULT_ROOT,
  trackedFiles = listGitTrackedFiles(cwd),
  readFile = (filePath) => fs.readFileSync(path.join(cwd, filePath), "utf8"),
} = {}) {
  return trackedFiles
    .map(normalizeGitPath)
    .filter((filePath) => isCodeFile(filePath))
    .filter((filePath) => !isExcludedPath(filePath))
    .filter((filePath) => isPotentialDataModelLocation(filePath))
    .map((filePath) => {
      let content = "";
      try {
        content = readFile(filePath);
      } catch (error) {
        return {
          path: filePath,
          included: false,
          reasons: [`read-error:${error.code || error.message}`],
          matchedTerms: [],
        };
      }

      const contentMatches = contentReasons(content);
      const reasons = [...pathReasons(filePath), ...contentMatches];
      return {
        path: filePath,
        included: hasStrongPathMatch(filePath) || contentMatches.length > 0,
        reasons,
        matchedTerms: extractMatchedTerms(content),
      };
    })
    .filter((file) => file.included)
    .map(({ included, ...file }) => file)
    .sort((a, b) => a.path.localeCompare(b.path));
}

if (require.main === module) {
  const cwd = process.argv[2] ? path.resolve(process.argv[2]) : DEFAULT_ROOT;
  process.stdout.write(`${JSON.stringify(discoverDataModelFiles({ cwd }), null, 2)}\n`);
}

module.exports = {
  discoverDataModelFiles,
  listGitTrackedFiles,
  isCodeFile,
  isExcludedPath,
};
