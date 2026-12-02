"use strict";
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

function loadedBy(file, seen = new Set()) {
  if (seen.has(file)) return seen;
  seen.add(file);
  if (!/\.m?js$/.test(file)) return seen;
  for (const [, , to] of read(file).matchAll(/\brequire\(\s*(["'])(\.{1,2}\/[^"']+)\1\s*\)/g)) {
    const base = path.posix.join(path.posix.dirname(file), to);
    const found = [base, base + ".js", base + ".json"].find(isFile);
    if (found) loadedBy(found, seen);
  }
  return seen;
}

function logicOf(check) {
  const code = read(CHECKS_DIR + check).replace(/^[ \t]*#.*$/gm, "");
  const all = new Set();
  for (const [named] of code.matchAll(/(?:scripts|functions)\/[\w.\/-]+\.(?:js|mjs|sh)/g)) if (isFile(named)) loadedBy(named, all);
  all.delete(CHECKS_DIR + check);
  return [...all].sort();
}

const scriptsJsRule = JSON.parse(read("scripts/verify/modularity-budgets.json")).rules.find((rule) => rule.id === "scripts-js");
const NO_BASELINE = '{\n  "baseline": {}\n}\n';
const LONG_LINE = "enum Resolver {\n    static func range(startDate: Int, pastEnd: Int, calendar: Int) -> Int {\n" + " ".repeat(12) + "return " + "startDate + pastEnd + calendar + ".repeat(4) + "0\n    }\n}\n";
const CASES = {
  "10-swiftlint.sh": {
    files: { "parentodo-ios/.swiftlint.yml": read("parentodo-ios/.swiftlint.yml"), "parentodo-ios/Parentodo/Sources/Models/LongLine.swift": LONG_LINE },
    finding: /^SWIFTLINT: Line Length Violation: .* at parentodo-ios\/Parentodo\/Sources\/Models\/LongLine\.swift:3\. Fix: \S/m,
    rules: ["parentodo-ios/.swiftlint.yml"],
  },
  "50-functions-tests.sh": {
    copies: ["scripts/build/lib/proc-start.sh", "scripts/verify/functions-test-trace.js"],
    files: {
      "functions/package.json": '{ "name": "functions" }\n',
      "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
      "functions/node_modules/firebase-admin/package.json": "{}\n",
      "functions/node_modules/.package-lock.json": "{}\n",
      "functions/test/a.test.js": 'require("node:test")("a test", () => { throw new Error("broken"); });\n',
      "scripts/verify/functions-test-deps.txt": "functions/test/a.test.js\tfunctions/test/a.test.js\n",
    },
    finding: /^FUNCTIONS:TESTS_FAILED: .*\. Fix: \S/m,
  },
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
  "65-lock-hermetic.sh": {
    files: { "scripts/verify/demo-lock.test.js": 'const lock = "/tmp/parentodo-dev-build' + '.lock";\n' },
    finding: /^LOCK_HERMETIC: a test names this Mac's dev\/build lock \/tmp\/parentodo-dev-build\.lock at scripts\/verify\/demo-lock\.test\.js:1\. Fix: \S/m,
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

function testBeside(file) {
  const beside = file.replace(/\.m?js$/, ".test.js");
  return beside !== file && isFile(beside) ? [beside] : [];
}

function repoFor(t, check, { tests = false } = {}) {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-scope-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
  };
  git("init", "-q", "-b", "lane");
  const lib = fs.readdirSync(path.join(VERIFY, "lib")).filter((name) => !name.endsWith(".test.js")).map((name) => "scripts/verify/lib/" + name);
  for (const file of new Set([CHECKS_DIR + check, ...lib, ...logicOf(check), ...(CASES[check].copies || []), ...(tests ? [...HELPERS, ...logicOf(check)].flatMap(testBeside) : [])])) {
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
  const remove = (...files) => {
    base();
    git("rm", "-q", "--", ...files);
    return run();
  };
  return { stage, remove };
}

test("every check that narrows --staged to the staged paths has a case here", () => {
  const narrows = (check) => read(CHECKS_DIR + check).includes("${SELECTED[@]}") || logicOf(check).includes("scripts/verify/test-hygiene-lib.js");
  const found = fs.readdirSync(path.join(VERIFY, "checks.d")).filter((name) => name.endsWith(".sh") && narrows(name)).sort();
  assert.deepEqual(found, Object.keys(CASES).sort(), "a check that narrows --staged needs a case in CASES: a committed violation that it reports when only one of its own paths is staged");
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
