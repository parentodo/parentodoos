#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-schemes.js [path-to-project.yml]
//
// Fails unless project.yml declares both the Parentodo and ParentodoUITests
// schemes, the UI scheme's test action carries PARENTODO_EMULATOR_PORT_OFFSET,
// and the app scheme carries no environment block.

const fs = require("node:fs");
const path = require("node:path");

const REPO_ROOT = path.resolve(__dirname, "../..");
const DEFAULT_PROJECT = "parentodo-ios/project.yml";

function schemeBlocks(text) {
  const lines = text.split("\n");
  const start = lines.findIndex((line) => /^schemes:\s*$/.test(line));
  if (start === -1) return {};
  const blocks = {};
  let current = null;
  for (let i = start + 1; i < lines.length; i += 1) {
    const line = lines[i];
    if (/^\S/.test(line) && line.trim() !== "") break;
    const declared = /^  (\w+):\s*$/.exec(line);
    if (declared) {
      current = declared[1];
      blocks[current] = [];
      continue;
    }
    if (current) blocks[current].push(line);
  }
  return blocks;
}

function actionBlock(schemeLines, action) {
  const marker = `    ${action}:`;
  const from = schemeLines.findIndex((line) => line.trimEnd() === marker);
  if (from === -1) return [];
  const out = [];
  for (let i = from + 1; i < schemeLines.length; i += 1) {
    const line = schemeLines[i];
    if (/^    \S/.test(line)) break;
    out.push(line);
  }
  return out;
}

function inspect(text) {
  const blocks = schemeBlocks(text);
  const problems = [];
  const names = Object.keys(blocks);
  for (const required of ["Parentodo", "ParentodoUITests"]) {
    if (!blocks[required]) {
      problems.push(`scheme '${required}' is not declared under schemes: (one explicit scheme stops xcodegen from autocreating the other)`);
    }
  }
  if (blocks.Parentodo && blocks.Parentodo.some((line) => /^\s{4,}environmentVariables:\s*$/.test(line))) {
    problems.push("scheme 'Parentodo' declares an environment block; only the UI scheme carries the emulator port offset");
  }
  if (blocks.ParentodoUITests) {
    const test = actionBlock(blocks.ParentodoUITests, "test");
    const hasBlock = test.some((line) => /^      environmentVariables:\s*$/.test(line));
    const hasOffset = test.some((line) => /^\s+PARENTODO_EMULATOR_PORT_OFFSET:/.test(line));
    if (!hasBlock || !hasOffset) {
      problems.push("scheme 'ParentodoUITests' test action does not carry PARENTODO_EMULATOR_PORT_OFFSET, so the UI pass cannot reach the emulator");
    }
  }
  return { schemes: Object.keys(blocks), problems };
}

function main(argv) {
  const target = path.resolve(REPO_ROOT, argv[0] || DEFAULT_PROJECT);
  if (!fs.existsSync(target)) {
    console.log(`[schemes] ERROR ${path.relative(REPO_ROOT, target)} not found`);
    return 2;
  }
  const { schemes, problems } = inspect(fs.readFileSync(target, "utf8"));
  if (problems.length > 0) {
    for (const problem of problems) console.log(`[schemes] ERROR ${problem}`);
    return 1;
  }
  console.log(`[schemes] ${schemes.join(", ")} declared; UI scheme carries the emulator port offset`);
  return 0;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = { inspect, schemeBlocks, actionBlock };
