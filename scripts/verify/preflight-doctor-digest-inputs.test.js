const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const os = require("node:os");
const { checksScriptsPath } = require("./preflight-doctor.fixture");

const gitEnv = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith("GIT_")));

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

function digestFilesUnder(repo, literal) {
  const listed = spawnSync("git", ["--literal-pathspecs", "ls-files", "-co", "--exclude-standard", "-z", "--", literal], {
    cwd: repo,
    encoding: "utf8",
    env: gitEnv,
  });
  assert.equal(listed.status, 0, listed.stderr);
  return listed.stdout
    .split("\0")
    .filter((entry) => entry && fs.statSync(path.join(repo, entry), { throwIfNoEntry: false })?.isFile());
}

function scriptTestsDigestInputs(repo) {
  const listed = spawnSync(
    "bash",
    ["-c", `set -euo pipefail; source "${checksScriptsPath}"; script_tests_digest_inputs "$1"`, "_", repo],
    { encoding: "utf8", env: gitEnv },
  );
  assert.equal(listed.status, 0, listed.stderr);
  return new Set(listed.stdout.split("\n").filter(Boolean));
}

test("the digest guard expands a directory to the files the digest reads", (t) => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-digest-guard-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const sources = path.join(repo, "parentodo-ios", "Parentodo", "Sources");
  fs.mkdirSync(path.join(sources, "Views"), { recursive: true });
  fs.writeFileSync(path.join(repo, ".gitignore"), ".DS_Store\n");
  fs.writeFileSync(path.join(sources, "Tracked.swift"), "let a = 1\n");
  fs.writeFileSync(path.join(sources, "Deleted.swift"), "let c = 3\n");
  fs.writeFileSync(path.join(sources, "Views", "New.swift"), "let b = 2\n");
  fs.writeFileSync(path.join(sources, "Views", "Café.swift"), "let d = 4\n");
  fs.writeFileSync(path.join(sources, ".DS_Store"), "finder\n");
  fs.writeFileSync(path.join(sources, "Views", ".DS_Store"), "finder\n");
  for (const args of [["init", "-q"], ["add", ".gitignore", "parentodo-ios/Parentodo/Sources/Tracked.swift", "parentodo-ios/Parentodo/Sources/Deleted.swift"]]) {
    const git = spawnSync("git", args, { cwd: repo, encoding: "utf8", env: gitEnv });
    assert.equal(git.status, 0, git.stderr);
  }
  fs.rmSync(path.join(sources, "Deleted.swift"));

  const expanded = digestFilesUnder(repo, "parentodo-ios/Parentodo/Sources").sort();
  assert.deepEqual(expanded, [
    "parentodo-ios/Parentodo/Sources/Tracked.swift",
    "parentodo-ios/Parentodo/Sources/Views/Café.swift",
    "parentodo-ios/Parentodo/Sources/Views/New.swift",
  ], "an ignored .DS_Store or a deleted tracked file is not a digest input, and an untracked new .swift is");
  const inputs = [...scriptTestsDigestInputs(repo)].filter((file) => file.startsWith("parentodo-ios/Parentodo/Sources/"));
  assert.deepEqual(expanded, inputs.sort());
});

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
  const inputs = scriptTestsDigestInputs(repo);
  assert.ok(inputs.has("scripts/verify/preflight/checks-scripts.sh"), "the digest misses the scripts tree");

  const testFiles = spawnSync("git", ["ls-files", "*.test.js"], { cwd: repo, encoding: "utf8", env: gitEnv })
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
    for (const entry of digestFilesUnder(repo, literal)) if (!inputs.has(entry)) missing.push(entry);
  }
  assert.deepEqual(missing, [], "add these to SCRIPT_TESTS_DIGEST_REINCLUDE in checks-scripts.sh");
});
