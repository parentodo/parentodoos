const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { checksScriptsPath } = require("./preflight-doctor.fixture");

// Only a test that resolves the real checkout from __dirname can read it; the rest name fixture paths.
const REAL_CHECKOUT = /__dirname,\s*(['"`])\.\.\/\.\.|__dirname,\s*(['"`])\.\.\2,\s*\2\.\.\2/;
const REAL_ROOT_BINDING = /\b(?:const|let|var)\s+(\w+)\s*=\s*path\.(?:join|resolve)\(\s*__dirname,\s*(?:(['"`])\.\.\/\.\.\2|(['"`])\.\.\3,\s*\3\.\.\3)\s*\)/g;
const APP_TREE = /^parentodo-ios\/(?:Parentodo\/Sources|ParentodoTests|ParentodoUITests)(?:\/|$)/;

function appTreePathsNamed(source) {
  const named = new Set();
  if (!REAL_CHECKOUT.test(source)) return named;
  for (const [, literal] of source.matchAll(/["'`](parentodo-ios\/(?:Parentodo\/Sources|ParentodoTests|ParentodoUITests)\/[^"'`$]+)["'`]/g)) {
    named.add(literal.replace(/\/$/, ""));
  }
  for (const [, root] of source.matchAll(REAL_ROOT_BINDING)) {
    const joined = new RegExp(`path\\.(?:join|resolve)\\(\\s*${root}((?:\\s*,\\s*(["'\`])[^"'\`$]+\\2)+)`, "g");
    for (const [, args] of source.matchAll(joined)) {
      const segments = [...args.matchAll(/(["'`])([^"'`$]+)\1/g)].map((m) => m[2]);
      const relative = segments.join("/").replace(/\/$/, "");
      if (APP_TREE.test(relative)) named.add(relative);
    }
  }
  return named;
}

test("the digest guard reads app paths that a real-checkout test builds with path.join", () => {
  const rooted = 'const repo = path.join(__dirname, "..", "..");\n';
  assert.deepEqual(
    [...appTreePathsNamed(rooted + 'const dir = path.join(repo, "parentodo-ios", "Parentodo", "Sources");\n')],
    ["parentodo-ios/Parentodo/Sources"],
  );
  assert.deepEqual(
    [...appTreePathsNamed('const ROOT = path.resolve(__dirname, "../..");\nconst dir = path.join(ROOT, "parentodo-ios/ParentodoTests/Lint");\n')],
    ["parentodo-ios/ParentodoTests/Lint"],
  );
  assert.deepEqual(
    [...appTreePathsNamed(rooted + 'const f = path.join(fixture.root, "parentodo-ios", "Parentodo", "Sources", "A.swift");\n')],
    [],
  );
});

test("every app or test source a script test names is a digest input", () => {
  const repo = path.join(__dirname, "..", "..");
  const listed = spawnSync(
    "bash",
    ["-c", `set -euo pipefail; source "${checksScriptsPath}"; script_tests_digest_inputs "$1"`, "_", repo],
    { encoding: "utf8" },
  );
  assert.equal(listed.status, 0, listed.stderr);
  const inputs = new Set(listed.stdout.split("\n").filter(Boolean));
  assert.ok(inputs.has("scripts/verify/preflight/checks-scripts.sh"), "the digest misses the scripts tree");

  const testFiles = spawnSync("git", ["ls-files", "*.test.js"], { cwd: repo, encoding: "utf8" })
    .stdout.split("\n")
    .filter((file) => /^(scripts|parentodo-ios\/scripts)\//.test(file));
  assert.ok(testFiles.length > 0);
  const named = new Set();
  for (const file of testFiles) {
    for (const entry of appTreePathsNamed(fs.readFileSync(path.join(repo, file), "utf8"))) named.add(entry);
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
