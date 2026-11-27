#!/usr/bin/env node
"use strict";
// Which script tests (scripts/**/*.test.js and parentodo-ios/scripts/**/*.test.js) a change can affect, for the git
// hook scripts/verify/checks.d/53-script-tests.sh. The merge gate still runs every script test (preflight
// check_script_tests), so this list only makes the hook stronger than running none.
// scripts/verify/script-test-deps.txt lists, per script test, every repo path it loads or reads. It is written by
// running the tests under scripts/verify/functions-test-trace.js, never by hand. The modes (--select, --run, --check,
// --current, --record) are in scripts/verify/lib/test-deps.js.
// A command that is not node (bash, git, swiftlint, ...) is not traced. The repo files its arguments name, and the
// files a named shell script sources by a literal path (one level, sourcedBy in lib/test-deps.js), select the test.
// Everything else it reads (a file a script reads through cat, a folder git lists) does not: the "#child" lines of
// the list name each such command, and the gate catches what the hook misses.
// scripts/verify/script-test-gate-only.txt names the few long tests the hook never runs; it prints each one it skips.
const fs = require("node:fs");
const path = require("node:path");
const { testDeps, TRACER, LIB } = require("./lib/test-deps");

const ROOT = path.resolve(__dirname, "../..");
const MANIFEST = "scripts/verify/script-test-deps.txt";
const SELF = "scripts/verify/script-test-deps.js";
const GATE_ONLY = "scripts/verify/script-test-gate-only.txt";
const TEST_ROOTS = ["scripts", "parentodo-ios/scripts"];

// The same files as preflight's check_script_tests: every *.test.js under the two folders, node_modules left out.
function listTests(root) {
  const found = [];
  const walk = (rel) => {
    let names;
    try { names = fs.readdirSync(path.join(root, rel), { withFileTypes: true }); } catch (error) {
      if (error && error.code === "ENOENT") return;
      throw error;
    }
    for (const one of names) {
      const child = rel + "/" + one.name;
      if (one.isDirectory()) { if (one.name !== "node_modules") walk(child); } else if (one.name.endsWith(".test.js")) found.push(child);
    }
  };
  for (const dir of TEST_ROOTS) walk(dir);
  return found.sort();
}

const deps = testDeps({
  label: "SCRIPT_TESTS",
  manifest: MANIFEST,
  self: SELF,
  harness: [TRACER, LIB, SELF, MANIFEST, GATE_ONLY, "scripts/verify/checks.d/53-script-tests.sh", "scripts/verify/lib/changed-paths.js"],
  harnessDirs: [],
  // Node reads package.json files, .npmrc, the node version files and node_modules without the fs calls the tracer
  // sees. functions/package-lock.json is not here: a script test that loads a functions dependency is not selected by
  // a lock change (the gate runs it).
  resolution: (file) => /(^|\/)node_modules\//.test(file) || /^(\.npmrc|\.nvmrc|\.node-version)$/.test(file)
    || /^(scripts\/|parentodo-ios\/scripts\/)?package(-lock)?\.json$/.test(file),
  listTests,
  runDir: "",
  children: "listed",
  gateOnly: GATE_ONLY,
  noneWho: "script test",
  testsAt: "scripts/**/*.test.js",
  recordWhat: "a script test file (scripts/**/*.test.js or parentodo-ios/scripts/**/*.test.js",
  failedWhat: "script tests",
  failedAt: "scripts",
  runHint: (tests) => "node --test " + tests.join(" "),
  fullRunHint: "node --test " + TEST_ROOTS.map((dir) => "'" + dir + "/**/*.test.js'").join(" "),
});

const { select, parseManifest, parseGateOnly, formatManifest, HARNESS } = deps;
const selectOrFull = (changed, root = ROOT) => deps.selectOrFull(changed, root);

module.exports = { select, selectOrFull, parseManifest, parseGateOnly, formatManifest, listTests, MANIFEST, GATE_ONLY, HARNESS, ROOT };

if (require.main === module) process.exitCode = deps.main(process.argv.slice(2), ROOT);
