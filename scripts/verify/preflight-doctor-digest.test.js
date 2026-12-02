const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { checksScriptsPath } = require("./preflight-doctor.fixture");


function scriptTestsDigestInputs(repo) {
  const listed = spawnSync(
    "bash",
    ["-c", `set -euo pipefail; source "${checksScriptsPath}"; script_tests_digest_inputs "$1"`, "_", repo],
    { encoding: "utf8" },
  );
  assert.equal(listed.status, 0, listed.stderr);
  const inputs = new Set(listed.stdout.split("\n").filter(Boolean));
  assert.ok(inputs.has("scripts/verify/preflight/checks-scripts.sh"), "the digest misses the scripts tree");
  return inputs;
}

test("every app or test source a break of the red table edits or removes is a digest input", () => {
  const repo = path.join(__dirname, "..", "..");
  const inputs = scriptTestsDigestInputs(repo);
  const { RED } = require("./red-fixtures");
  const broken = new Set();
  for (const entry of Object.values(RED)) {
    for (const red of entry.reds || []) {
      for (const step of [...(red.given || []), ...red.breaks]) {
        const target = step.edit || step.remove || step.to;
        if (target && /^parentodo-ios\/(Parentodo\/Sources|ParentodoTests|ParentodoUITests)\//.test(target) && fs.existsSync(path.join(repo, target))) broken.add(target);
      }
    }
  }
  assert.ok(broken.has("parentodo-ios/ParentodoTests/DSMetricTests.swift"), "the rows were not read: row 62 edits DSMetricTests.swift");
  assert.deepEqual([...broken].filter((target) => !inputs.has(target)), [], "script_tests_digest_inputs must list every file a break changes, read from the table");
});

test("every app or test source a script test names is a digest input", () => {
  const repo = path.join(__dirname, "..", "..");
  const inputs = scriptTestsDigestInputs(repo);

  const testFiles = spawnSync("git", ["ls-files", "*.test.js"], { cwd: repo, encoding: "utf8" })
    .stdout.split("\n")
    .filter((file) => /^(scripts|parentodo-ios\/scripts)\//.test(file));
  assert.ok(testFiles.length > 0);
  const named = new Set();
  for (const file of testFiles) {
    const source = fs.readFileSync(path.join(repo, file), "utf8");
    // Only a test that resolves the real checkout from __dirname can read it; the rest name fixture paths.
    if (!/__dirname,\s*(['"`])\.\.\/\.\.|__dirname,\s*(['"`])\.\.\2,\s*\2\.\.\2/.test(source)) continue;
    for (const [, literal] of source.matchAll(/["'`](parentodo-ios\/(?:Parentodo\/Sources|ParentodoTests|ParentodoUITests)\/[^"'`$]+)["'`]/g)) {
      named.add(literal.replace(/\/$/, ""));
    }
  }
  const missing = [];
  for (const literal of named) {
    const absolute = path.join(repo, literal);
    if (!fs.existsSync(absolute)) continue;
    const files = fs.statSync(absolute).isDirectory()
      ? fs.readdirSync(absolute, { recursive: true })
          .map((entry) => path.join(literal, entry))
          .filter((entry) => fs.statSync(path.join(repo, entry)).isFile())
      : [literal];
    for (const entry of files) if (!inputs.has(entry)) missing.push(entry);
  }
  assert.deepEqual(missing, [], "add these to SCRIPT_TESTS_DIGEST_REINCLUDE in checks-scripts.sh");
});
