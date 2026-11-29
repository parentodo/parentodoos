#!/usr/bin/env node
"use strict";
// RED-FIXTURE (scripts/verify/checks.d/65-red-fixtures.sh): no check may exist without a red entry, and a delegated
// red entry must still be a real one when the commit changes its check or its test.
//   --all      the checks.d folder and the RED table (scripts/verify/red-fixtures.js) name the same checks, and every
//              delegated row names a script test that preflight's check_script_tests runs.
//   --staged   the same, when the commit stages a check, the table, a delegated row's test file or this checker and
//              what it loads (OWN). For each delegated
//              row whose check script or test file is staged it also runs the proof of scripts/verify/lib/red-proof.js
//              in a lane clone of the staged tree: the named test passes unskipped, passes again with a line that never runs added to the check (before its first command and at its end), fails once
//              that line runs and ends the check, with exit 0 and with a silent exit 1, and makes the unchanged check print a finding that matches the row's verdict, which a usage error or a "could not run" refusal never does.
//              A commit that stages only the proof (OWN, the table) proves no row: one proof takes minutes, and
//              preflight's script tests (checks-red-fixtures.test.js) prove every row before a merge.
const fs = require("node:fs");
const path = require("node:path");
const { RED, parity } = require("./red-fixtures");
const { proveDelegated, scriptTestFiles } = require("./lib/red-proof");
const { selectStaged, SelectError } = require("./lib/select");
const { laneClone } = require("./lane-clone.fixture");

const ID = "RED-FIXTURE";
const TABLE = "scripts/verify/red-fixtures.js";
const CHECKS = "scripts/verify/checks.d/";
const OWN = ["scripts/verify/check-red-fixtures.js", "scripts/verify/lib/red-proof.js", "scripts/verify/lane-clone.fixture.js", "scripts/verify/lib/test-events-reporter.mjs", "scripts/verify/preflight/script-test-files.sh"];

function say(line) {
  try {
    fs.writeSync(3, line + "\n");
  } catch {
    process.stderr.write(line + "\n");
  }
}

function findings(root, mode) {
  const delegated = Object.entries(RED).filter(([, entry]) => entry.kind === "delegated");
  let staged = null;
  if (mode === "--staged") {
    const selection = selectStaged({ root, id: ID, pathspecs: [CHECKS, TABLE, ...new Set(delegated.map(([, entry]) => entry.file))], own: OWN });
    if (selection.kind === "skip") return [];
    staged = selection.paths;
  }
  const out = parity(root).map((one) => `${ID}: ${one.problem}, at ${one.at}:1. Fix: ${one.fix}.`);
  const gated = scriptTestFiles(root);
  for (const [check, entry] of delegated) {
    if (!gated.includes(entry.file)) out.push(`${ID}: the red entry of ${check} names ${entry.file}, which is not a script test that preflight's check_script_tests runs, so the gate would never run its red test, at ${TABLE}:1. Fix: name a test file under scripts/ that ends in .test.js in the row of ${check}.`);
  }
  const toProve = staged === null ? [] : delegated.filter(([check, entry]) => staged.includes(CHECKS + check) || staged.includes(entry.file));
  if (toProve.length === 0) return out;
  say(`${ID}: proving the red test of ${toProve.map(([check]) => check.slice(0, 2)).join(", ")} with a line that never runs added to the check (two ways), with the same line ending the check (two ways) and with a copy of what the check prints, in a copy of the staged tree.`);
  const clone = laneClone({ source: root, branch: "red-proof-lane", heavy: true });
  try {
    for (const [check, entry] of toProve) {
      const proof = proveDelegated(clone, check, entry);
      if (!proof.ok) out.push(`${ID}: ${proof.problem}, at ${entry.file}:1. Fix: make the test "${entry.name}" run the real ${CHECKS}${check} on an input it must refuse and assert the finding it prints (a line that matches ${entry.verdict}), with no skip; or name a test that does in the row of ${check} in ${TABLE}.`);
    }
  } finally {
    clone.remove();
  }
  return out;
}

function main(argv) {
  const mode = argv[0];
  if (argv.length !== 1 || (mode !== "--staged" && mode !== "--all")) {
    process.stderr.write("usage: check-red-fixtures.js --staged|--all\n");
    return 2;
  }
  const root = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
  let out;
  try {
    out = findings(root, mode);
  } catch (error) {
    if (!(error instanceof SelectError)) throw error;
    out = [error.message];
  }
  for (const line of out) console.log(line);
  return out.length ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));
module.exports = { findings };
