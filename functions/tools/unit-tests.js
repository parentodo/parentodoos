#!/usr/bin/env node
"use strict";
// npm test: runs every test/*.test.js except the emulator suites (*.integration.test.js),
// which scripts/verify/run-functions-emulator-suite.sh runs. A glob, not a hand list, so a
// new test file cannot be left out (f50b295a added one that npm test skipped).

const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");

const TEST_DIR = path.join(__dirname, "..", "test");

function testFiles(dir = TEST_DIR) {
  const all = fs.readdirSync(dir).filter((name) => name.endsWith(".test.js")).sort();
  return {
    unit: all.filter((name) => !name.endsWith(".integration.test.js")),
    integration: all.filter((name) => name.endsWith(".integration.test.js")),
  };
}

function main() {
  const { unit } = testFiles();
  if (unit.length === 0) {
    console.error("FUNCTIONS:NO_TESTS: no unit test file found at functions/test/*.test.js:1. Fix: restore the test files.");
    return 1;
  }
  const result = spawnSync(process.execPath, ["--test", ...process.argv.slice(2), ...unit.map((name) => path.join("test", name))], {
    cwd: path.join(__dirname, ".."),
    stdio: "inherit",
  });
  return result.status ?? 1;
}

if (require.main === module) process.exitCode = main();

module.exports = { testFiles };
