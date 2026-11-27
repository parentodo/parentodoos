"use strict";
// A check that narrows --staged to the staged paths must judge the whole tree when the commit stages the check itself,
// a script it runs or loads, or the select helper: the staged change is then to how the check judges, and what it
// passed before has to be judged anew. Second attack (2026-11-27): 21, 73 and 75 handed SELECTED to their logic as the
// list of files to judge, and 60, 61 and 64 listed the staged test files, so such a commit judged nothing in the tree.
// Each case is a small git repo that holds the real check with its real logic and one committed violation. With an own
// path staged, the check reports that violation. With another path staged, it does not.
// Third attack (2026-11-27): 73 and 75 ask for the paths the commit still has, which drops a deleted one, so a commit
// that deleted their logic and its test recorded "nothing staged" and passed. A deleted own path is judged like an
// edited one: the check reports the violation, or fails on the file it can no longer load. The deleted test beside a
// logic file counts as an own path too.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const VERIFY = __dirname;
const REPO = path.join(VERIFY, "..", "..");
const CHECKS_DIR = "scripts/verify/checks.d/";
const HELPERS = ["scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/changed-paths.js"];
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_CHECK_SKIP_DIR", "PARENTODO_CHECK_NAME"]) delete env[name];

const read = (file) => fs.readFileSync(path.join(REPO, file), "utf8");
const isFile = (file) => fs.statSync(path.join(REPO, file), { throwIfNoEntry: false })?.isFile() === true;

// A script and every repo file it loads with a relative require(), followed in turn. Read here and not through
// select.js, so the two readings check each other.
function loadedBy(file, seen = new Set()) {
  if (seen.has(file)) return seen;
  seen.add(file);
  if (!/\.m?js$/.test(file)) return seen;
  for (const [, , to] of read(file).matchAll(/\brequire\(\s*(["'])(\.{1,2}\/[^"']+)\1\s*\)/g)) {
    const base = path.posix.join(path.posix.dirname(file), to);
    // A require() of no file is text, not a load: test-line-scan.js holds one inside a pattern.
    const found = [base, base + ".js", base + ".json"].find(isFile);
    if (found) loadedBy(found, seen);
  }
  return seen;
}

// The scripts a check's text names outside its comment lines, and everything they load.
function logicOf(check) {
  const code = read(CHECKS_DIR + check).replace(/^[ \t]*#.*$/gm, "");
  const all = new Set();
  for (const [named] of code.matchAll(/(?:scripts|functions)\/[\w.\/-]+\.(?:js|mjs|sh)/g)) if (isFile(named)) loadedBy(named, all);
  all.delete(CHECKS_DIR + check);
  return [...all].sort();
}

const scriptsJsRule = JSON.parse(read("scripts/verify/modularity-budgets.json")).rules.find((rule) => rule.id === "scripts-js");
const NO_BASELINE = '{\n  "baseline": {}\n}\n';
// files: the committed tree besides the check and its logic. finding: the line the committed violation must get.
// rules: data files whose staged change also changes the verdict on every file.
const CASES = {
  "21-modularity.sh": {
    files: { "scripts/verify/modularity-budgets.json": JSON.stringify({ rules: [scriptsJsRule], baseline: {} }, null, 2) + "\n", "scripts/tools/big.js": "module.exports = {};\n".repeat(700) },
    finding: /^MODULARITY: scripts\/tools\/big\.js has 700 lines, over the 600-line budget of rule scripts-js at scripts\/tools\/big\.js:1\. Fix: \S/m,
  },
  "60-test-no-skip.sh": {
    files: { "scripts/verify/test-skip-baseline.json": NO_BASELINE, "parentodo-ios/ParentodoTests/OffTests.swift": 'import XCTest\n\nfinal class OffTests: XCTestCase {\n    func testOff() throws { throw XCTSkip("later") }\n}\n' },
    finding: /^TEST_NO_SKIP: a test is switched off, so it can never fail at parentodo-ios\/ParentodoTests\/OffTests\.swift:4\. Fix: \S/m,
    rules: ["scripts/verify/test-skip-baseline.json"],
  },
  "61-test-hygiene.sh": {
    files: { "scripts/verify/test-hygiene-baseline.json": NO_BASELINE, "parentodo-ios/ParentodoTests/SleepyTests.swift": "import Testing\n\n@Test func sleepy() async throws {\n    try await Task.sleep(for: .seconds(1))\n}\n" },
    finding: /^TEST_NO_SLEEP: a test waits a fixed amount of wall time at parentodo-ios\/ParentodoTests\/SleepyTests\.swift:4\. Fix: \S/m,
    rules: ["scripts/verify/test-hygiene-baseline.json"],
  },
  "64-tight-bounds.sh": {
    files: { "scripts/tools/bound.test.js": read("scripts/verify/fixtures/red-fixtures/tight-bound.test.js.fixture") },
    finding: /^TIGHT_BOUND: .* is 1 s, below the floor of 5 min .*, at scripts\/tools\/bound\.test\.js:\d+\. Fix: \S/m,
  },
  "73-raw-xcodebuild.sh": {
    files: { "scripts/verify/raw-xcodebuild-baseline.json": '{\n  "files": {}\n}\n', "scripts/dev/x.sh": "#!/bin/bash\nxcodebuild build\n" },
    finding: /^RAW-XCODEBUILD: scripts\/dev\/x\.sh runs raw xcodebuild 1 time\(s\), baseline 0 at scripts\/dev\/x\.sh:2\. Fix: \S/m,
    rules: ["scripts/verify/raw-xcodebuild-baseline.json"],
  },
  "75-simulator-guard.sh": {
    files: { "scripts/dev/boot.sh": '#!/bin/bash\nxcrun simctl boot "$1"\n' },
    finding: /^SIMULATOR-GUARD: scripts\/dev\/boot\.sh picks a simulator without the M4 guard, .* at scripts\/dev\/boot\.sh:2\. Fix: \S/m,
  },
};
// Checks that narrow too and prove the same rule in a test of their own, which needs a tool or a stubbed install.
const PROVEN_ELSEWHERE = {
  "10-swiftlint.sh": "hook-checks.test.js, 10-swiftlint --staged lints every tracked file when .swiftlint.yml or the check itself is staged",
  "50-functions-tests.sh": "hook-checks.test.js, 50-functions-tests --staged runs the full set when only the check or the helper that selects for it is staged",
};

// The test that sits beside a logic file, when it has one.
function testBeside(file) {
  const beside = file.replace(/\.m?js$/, ".test.js");
  return beside !== file && isFile(beside) ? [beside] : [];
}

// The check's repo: the check, the lib folder, the check's logic and the case's files, committed. tests: the test
// beside each logic file too.
function repoFor(t, check, { tests = false } = {}) {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-scope-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
  };
  git("init", "-q", "-b", "lane");
  const lib = fs.readdirSync(path.join(VERIFY, "lib")).filter((name) => !name.endsWith(".test.js")).map((name) => "scripts/verify/lib/" + name);
  for (const file of new Set([CHECKS_DIR + check, ...lib, ...logicOf(check), ...(tests ? [...HELPERS, ...logicOf(check)].flatMap(testBeside) : [])])) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(REPO, file), path.join(repo, file));
    fs.chmodSync(path.join(repo, file), fs.statSync(path.join(REPO, file)).mode & 0o777);
  }
  for (const [file, text] of Object.entries(CASES[check].files)) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), text);
  }
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  // Back to the committed tree, then one file changed and staged. The change is valid in the file's language, so the
  // check does not fail on a syntax error instead.
  const run = () => {
    const result = spawnSync("bash", [path.join(repo, CHECKS_DIR, check), "--staged"], { cwd: repo, encoding: "utf8", env: { ...env, PARENTODO_CHECK_ROOT: repo }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
    return { status: result.status, out: result.stdout + result.stderr + (result.output[3] || "") };
  };
  const base = () => {
    git("reset", "-q", "--hard");
    git("clean", "-q", "-fd");
  };
  const stage = (file) => {
    base();
    const full = path.join(repo, file);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    if (!fs.existsSync(full)) fs.writeFileSync(full, "a note\n");
    else fs.appendFileSync(full, /\.m?js$/.test(file) ? "\n// edited\n" : file.endsWith(".json") ? "\n" : "\n# edited\n");
    git("add", file);
    return run();
  };
  // Back to the committed tree, then the given files deleted and staged.
  const remove = (...files) => {
    base();
    git("rm", "-q", "--", ...files);
    return run();
  };
  return { stage, remove };
}

test("every check that narrows --staged to the staged paths has a case here", () => {
  // Found in the folder: the check's text hands SELECTED on, or its logic loads the staged-file lister of the test checks.
  // 64 came to light this way: it loads that file and listed the staged paths itself.
  const narrows = (check) => read(CHECKS_DIR + check).includes("${SELECTED[@]}") || logicOf(check).includes("scripts/verify/test-hygiene-lib.js");
  const found = fs.readdirSync(path.join(VERIFY, "checks.d")).filter((name) => name.endsWith(".sh") && narrows(name)).sort();
  const listed = [...Object.keys(CASES), ...Object.keys(PROVEN_ELSEWHERE)].sort();
  assert.deepEqual(found, listed, "a check that narrows --staged needs a case in CASES: a committed violation that it reports when only one of its own paths is staged");
});

for (const [check, spec] of Object.entries(CASES)) {
  test(check + " --staged judges the whole tree when the commit stages only the check, its logic, the select helper or its rule file", (t) => {
    const { stage } = repoFor(t, check);
    const own = [...new Set([CHECKS_DIR + check, ...HELPERS, ...logicOf(check), ...(spec.rules || [])])];
    assert.ok(own.length > HELPERS.length + 1, check + " has logic of its own: " + own.join(" "));
    for (const file of own) {
      const result = stage(file);
      assert.equal(result.status, 1, "only " + file + " staged: " + result.out);
      assert.match(result.out, spec.finding, "only " + file + " staged");
    }
  });

  test(check + " --staged reports the violation or fails on the missing file, and never skips, when the commit deletes its logic, the select helper or its rule file", (t) => {
    const { remove } = repoFor(t, check, { tests: true });
    const silent = [];
    for (const file of new Set([...HELPERS, ...logicOf(check), ...(spec.rules || [])])) {
      const result = remove(file, ...testBeside(file));
      const told = spec.finding.test(result.out) || result.out.includes(path.basename(file).replace(/\.\w+$/, ""));
      if (result.status === 0 || result.out.includes("skipped:") || !told) silent.push(file + " deleted: exit " + result.status + ", " + (result.out.trim() || "no output"));
      // The test beside a logic file, deleted alone: the logic is all there, so the check reports the violation.
      for (const beside of testBeside(file)) {
        const alone = remove(beside);
        if (alone.status !== 1 || !spec.finding.test(alone.out)) silent.push(beside + " deleted alone: exit " + alone.status + ", " + (alone.out.trim().slice(0, 300) || "no output"));
      }
    }
    assert.deepEqual(silent, []);
  });

  test(check + " --staged still judges only the staged paths when none of them is its own", (t) => {
    const result = repoFor(t, check).stage("docs/note.md");
    assert.equal(result.status, 0, result.out);
    assert.doesNotMatch(result.out, spec.finding);
  });
}
