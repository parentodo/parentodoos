#!/usr/bin/env node
"use strict";
// Which Cloud Functions unit tests a change can affect, and the proof that the answer is complete (the git hook
// scripts/verify/checks.d/50-functions-tests.sh, and the merge gate through scripts/build/local-build.sh).
// scripts/verify/functions-test-deps.txt lists, per unit test file, every repo path it loads or reads. It is written
// by running the tests under scripts/verify/functions-test-trace.js, never by hand. The modes (--select, --run,
// --check, --current, --record) are in scripts/verify/lib/test-deps.js. A test that starts a command that is not node
// is "*", always selected.
const path = require("node:path");
const { testDeps, affects, covered, TRACER, LIB } = require("./lib/test-deps");
const { testFiles } = require("../../functions/tools/unit-tests");

const ROOT = path.resolve(__dirname, "../..");
const MANIFEST = "scripts/verify/functions-test-deps.txt";
const SELF = "scripts/verify/functions-test-deps.js";
const TEST_DIR = "functions/test/";

const deps = testDeps({
  label: "FUNCTIONS",
  manifest: MANIFEST,
  self: SELF,
  // A change to one of these can change what every test does or which tests run, so it selects the full set.
  harness: ["functions/package.json", "functions/package-lock.json", TRACER, LIB, SELF, MANIFEST, "scripts/verify/checks.d/50-functions-tests.sh", "scripts/build/lib/functions-deps.sh"],
  harnessDirs: ["functions/tools/"],
  // Node itself reads the nearest package.json ("type", "exports", "imports"), .npmrc and the node version files, and
  // walks node_modules, without the fs calls the tracer sees. Any such file can change how every module loads.
  resolution: (file) => /(^|\/)node_modules\//.test(file) || /^(\.npmrc|\.nvmrc|\.node-version)$/.test(file)
    || (file.startsWith("functions/") && /(^|\/)(package\.json|\.npmrc|\.nvmrc|\.node-version)$/.test(file)),
  listTests: (root) => testFiles(path.join(root, "functions/test")).unit.map((name) => TEST_DIR + name),
  runDir: "functions",
  children: "star",
  serialRun: false,
  noneWho: "functions test",
  testsAt: "functions/test/*.test.js",
  recordWhat: "a unit test file (functions/test/<name>.test.js",
  failedWhat: "Cloud Functions unit tests",
  failedAt: "functions/test",
  runHint: (tests) => "cd functions && node --test " + tests.map((t) => path.relative("functions", t)).join(" "),
  fullRunHint: "cd functions && node --test test/*.test.js (npm test)",
});

const { select, parseManifest, formatManifest, HARNESS, HARNESS_DIRS } = deps;
const unitTests = (root = ROOT) => deps.listTests(root);
const selectOrFull = (changed, root = ROOT) => deps.selectOrFull(changed, root);
const runTraced = (tests, root = ROOT, stdio = "inherit") => deps.runTraced(tests, root, stdio);
const findings = (tests, run, manifestText, full, root = ROOT) => deps.findings(tests, run, manifestText, full, root);
const recorded = (test, trace, root = ROOT) => deps.recorded(test, trace, root);

module.exports = { select, selectOrFull, parseManifest, formatManifest, findings, recorded, runTraced, unitTests, affects, covered, MANIFEST, HARNESS, HARNESS_DIRS };

if (require.main === module) process.exitCode = deps.main(process.argv.slice(2), ROOT);
