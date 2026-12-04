const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");

const { findings, emptyGlobRules, globToRegExp, measure, validateBaseline, staleBaselineEntries, coverageReport, formatCoverage } = require("./check-modularity.js");

function fixture(t, files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-modularity-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const [name, contents] of Object.entries(files)) {
    const full = path.join(root, name);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, contents);
  }
  return root;
}

test("glob matches nested paths and ignores siblings", () => {
  const re = globToRegExp("tests/**/*.swift");
  assert.ok(re.test("tests/a/b.swift"));
  assert.ok(re.test("tests/a.swift"));
  assert.ok(!re.test("tests/a/b.py"));
  assert.ok(!re.test("src/a/b.swift"));
});

// Past mistake: ab0e2bdd moved every script into a folder and left the rule glob "scripts/*.js",
// which has matched no file since; the 600-line budget silently stopped applying.
test("a rule glob that matches no file is reported (scripts/*.js after ab0e2bdd)", () => {
  const files = ["scripts/verify/a.js", "scripts/build/b.js"];
  const config = { rules: [{ id: "scripts-js", glob: "scripts/*.js", maxLines: 600 }, { id: "ok", glob: "scripts/**/*.js", maxLines: 600 }] };
  assert.deepEqual(emptyGlobRules(config, files).map((r) => r.id), ["scripts-js"]);
});

test("a rule whose every match is excluded counts as empty", () => {
  const config = { rules: [{ id: "x", glob: "a/**/*.js", exclude: ["a/**"], maxLines: 1 }] };
  assert.deepEqual(emptyGlobRules(config, ["a/b.js"]).map((r) => r.id), ["x"]);
});

test("every rule in the checked-in budgets matches a file in this tree", () => {
  const { walk } = require("./check-modularity.js");
  const config = JSON.parse(fs.readFileSync(path.join(__dirname, "modularity-budgets.json"), "utf8"));
  assert.deepEqual(emptyGlobRules(config, walk(path.join(__dirname, "../.."))).map((r) => r.id), []);
});

test("a comment-only line does not count against a Swift budget", () => {
  const root = fixture(test, {
    "src/Part.swift": ["// one", "// two", "let a = 1", ""].join("\n"),
  });
  const config = {
    rules: [{ id: "swift", glob: "src/**/*.swift", maxLines: 1, ignoreCommentOnlyLines: true }],
  };
  assert.equal(measure(config, ["src/Part.swift"], root).get("src/Part.swift").size, 1);
});

test("a catalog budget counts keys, not lines", () => {
  const catalog = { strings: { a: {}, b: {}, c: {} } };
  const root = fixture(test, { "Res/Cat.xcstrings": JSON.stringify(catalog, null, 2) });
  const config = { rules: [{ id: "catalog", glob: "Res/*.xcstrings", maxKeys: 2 }] };
  assert.equal(measure(config, ["Res/Cat.xcstrings"], root).get("Res/Cat.xcstrings").size, 3);
});

test("excluded paths are not measured", () => {
  const root = fixture(test, { "functions/test/big.js": "x\n".repeat(50) });
  const config = {
    rules: [{ id: "fns", glob: "functions/**/*.js", exclude: ["functions/test/**"], maxLines: 5 }],
  };
  assert.equal(measure(config, ["functions/test/big.js"], root).size, 0);
});

test("only the largest budget applies to a file matched twice", () => {
  const root = fixture(test, { "src/Both.swift": "x\n".repeat(10) });
  const config = {
    rules: [
      { id: "a", glob: "src/**/*.swift", maxLines: 2 },
      { id: "b", glob: "src/*.swift", maxLines: 20 },
    ],
  };
  const entry = measure(config, ["src/Both.swift"], root).get("src/Both.swift");
  assert.equal(entry.size, 10);
  assert.equal(entry.budget, 20);
});

test("a baselined file without a reason fails validation", () => {
  const problems = validateBaseline({ "src/Big.swift": { lines: 500 } });
  assert.equal(problems.length, 1);
  assert.match(problems[0], /needs a reason/);
});

test("a baselined file with an empty reason fails validation", () => {
  const problems = validateBaseline({ "src/Big.swift": { lines: 500, reason: "   " } });
  assert.equal(problems.length, 1);
  assert.match(problems[0], /needs a reason/);
});

test("coverage groups by extension with measured and unmeasured counts", () => {
  const root = fixture(test, {
    "src/A.swift": "x\n".repeat(30),
    "src/B.swift": "x\n".repeat(10),
    "src/C.py": "y\n".repeat(5),
    "docs/guide.md": "# t\n",
  });
  const config = { rules: [{ id: "swift", glob: "src/**/*.swift", maxLines: 100 }] };
  const files = ["src/A.swift", "src/B.swift", "src/C.py", "docs/guide.md"];
  const { byExtension } = coverageReport(config, files, root);
  assert.deepEqual(byExtension.map((row) => row.key), [".md", ".py", ".swift"]);
  const swift = byExtension.find((row) => row.key === ".swift");
  assert.equal(swift.measured, 2);
  assert.equal(swift.unmeasured, 0);
  assert.equal(swift.largest, 30);
  const py = byExtension.find((row) => row.key === ".py");
  assert.equal(py.measured, 0);
  assert.equal(py.unmeasured, 1);
  assert.deepEqual(py.examples, ["src/C.py"]);
});

test("coverage groups by top-level directory and lists unmeasured files", () => {
  const root = fixture(test, {
    "functions/index.js": "x\n".repeat(5),
    "scripts/check.js": "x\n".repeat(7),
    "scripts/other.js": "x\n".repeat(3),
  });
  const config = { rules: [{ id: "scripts", glob: "scripts/*.js", maxLines: 100 }] };
  const files = ["functions/index.js", "scripts/check.js", "scripts/other.js"];
  const { byDirectory } = coverageReport(config, files, root);
  assert.deepEqual(byDirectory.map((row) => row.key), ["functions", "scripts"]);
  const functions = byDirectory.find((row) => row.key === "functions");
  assert.equal(functions.measured, 0);
  assert.equal(functions.unmeasured, 1);
  assert.equal(functions.largest, 0);
  const scripts = byDirectory.find((row) => row.key === "scripts");
  assert.equal(scripts.measured, 2);
  assert.equal(scripts.largest, 7);
});

test("coverage output is stable across runs", () => {
  const root = fixture(test, {
    "src/B.swift": "x\n".repeat(3),
    "src/A.swift": "x\n".repeat(9),
    "notes.md": "# n\n",
  });
  const config = { rules: [{ id: "swift", glob: "src/**/*.swift", maxLines: 100 }] };
  const files = ["notes.md", "src/A.swift", "src/B.swift"];
  const first = formatCoverage(coverageReport(config, files, root));
  const second = formatCoverage(coverageReport(config, [...files].reverse(), root));
  assert.equal(first, second);
  assert.match(first, /coverage by extension/);
  assert.match(first, /coverage by top-level directory/);
});

test("the walk skips vendor and tool-state directories", () => {
  const root = fixture(test, {
    "src/Keep.swift": "let a = 1\n",
    "vendor/gem.rb": "x\n",
    ".omc/state.json": "{}\n",
    ".omx/run.log": "x\n",
    ".crashlytics/session.log": "x\n",
    ".swiftpm/config.json": "{}\n",
    "node_modules/pkg/index.js": "x\n",
  });
  const { walk, IGNORED_DIRECTORIES } = require("./check-modularity.js");
  assert.deepEqual(walk(root), ["src/Keep.swift"]);
  for (const name of ["vendor", ".omc", ".omx", ".crashlytics", ".swiftpm"]) {
    assert.ok(IGNORED_DIRECTORIES.has(name), `${name} should be ignored`);
  }
});

test("coverage hides dot directories unless asked for them", () => {
  const root = fixture(test, {
    ".hidden/A.swift": "x\n".repeat(4),
    ".hidden/tool.log": "x\n",
    "src/B.swift": "x\n".repeat(6),
  });
  const config = { rules: [{ id: "swift", glob: "**/*.swift", maxLines: 100 }] };
  const files = [".hidden/A.swift", ".hidden/tool.log", "src/B.swift"];
  const hidden = coverageReport(config, files, root);
  assert.deepEqual(hidden.byDirectory.map((row) => row.key), ["src"]);
  assert.deepEqual(hidden.byExtension.map((row) => row.key), [".swift"]);
  const all = coverageReport(config, files, root, { includeDotDirs: true });
  assert.deepEqual(all.byDirectory.map((row) => row.key), [".hidden", "src"]);
  const dot = all.byDirectory.find((row) => row.key === ".hidden");
  assert.equal(dot.measured, 1);
  assert.equal(dot.unmeasured, 1);
});

test("the shell budget covers every scripts directory in the tree", () => {
  const config = JSON.parse(fs.readFileSync(path.join(__dirname, "modularity-budgets.json"), "utf8"));
  const rule = config.rules.find((entry) => entry.id === "scripts-sh");
  const files = ["scripts/local-build.sh", "scripts/build/lib/test-passes.sh", "parentodo-ios/scripts/test.sh"];
  const root = fixture(test, Object.fromEntries(files.map((file) => [file, "x\n".repeat(3)])));
  assert.deepEqual([...measure({ rules: [rule] }, files, root).keys()].sort(), [...files].sort());
});

test("the checked-in baseline documents every exception", () => {
  const config = JSON.parse(fs.readFileSync(path.join(__dirname, "modularity-budgets.json"), "utf8"));
  assert.deepEqual(validateBaseline(config.baseline), []);
});

test("a baselined file inside its budget is a stale exception", () => {
  const measured = new Map([["src/Small.swift", { size: 10, budget: 400 }]]);
  const stale = staleBaselineEntries({ "src/Small.swift": { lines: 500, reason: "old" } }, measured);
  assert.equal(stale.length, 1);
  assert.match(stale[0].detail, /inside the 400 budget/);
});

test("a baselined file that is no longer measured is a stale exception", () => {
  const stale = staleBaselineEntries({ "src/Gone.swift": { lines: 500, reason: "old" } }, new Map());
  assert.equal(stale.length, 1);
  assert.match(stale[0].detail, /no longer measured/);
});

// The git-hook check (scripts/verify/checks.d/21-modularity.sh). Before it, only preflight ran the budget, so
// scripts/verify/agent-command-policy.js crossed 600 lines at a137bde0, reached 736 at 699d07b1 and was merged
// into dev/build by f66b8166; preflight then refused every build. The fixture is that file as 699d07b1 has it.
const checkScript = path.join(__dirname, "checks.d", "21-modularity.sh");
const pastPolicy = fs.readFileSync(path.join(__dirname, "fixtures", "modularity", "agent-command-policy-699d07b1.js.txt"), "utf8");
const scriptsJsRule = JSON.parse(fs.readFileSync(path.join(__dirname, "modularity-budgets.json"), "utf8"))
  .rules.find((rule) => rule.id === "scripts-js");

// A git repo with this checker, the real scripts-js rule and the given files, nothing staged.
function checkTree(t, files) {
  const root = fixture(t, {
    "scripts/verify/check-modularity.js": fs.readFileSync(path.join(__dirname, "check-modularity.js"), "utf8"),
    "scripts/verify/lib/changed-paths.js": fs.readFileSync(path.join(__dirname, "lib", "changed-paths.js"), "utf8"),
    "scripts/verify/lib/select.js": fs.readFileSync(path.join(__dirname, "lib", "select.js"), "utf8"),
    "scripts/verify/lib/select.sh": fs.readFileSync(path.join(__dirname, "lib", "select.sh"), "utf8"),
    "scripts/verify/modularity-budgets.json": `${JSON.stringify({ rules: [scriptsJsRule], baseline: {} }, null, 2)}\n`,
    ...files,
  });
  execFileSync("git", ["init", "-q"], { cwd: root });
  return root;
}

function runCheck(root, mode) {
  const run = spawnSync("bash", [checkScript, mode], { env: { ...process.env, PARENTODO_CHECK_ROOT: root }, encoding: "utf8" });
  return { status: run.status, output: run.stdout + run.stderr };
}

const policyPath = "scripts/verify/agent-command-policy.js";
const refusal = /^MODULARITY: scripts\/verify\/agent-command-policy\.js has 736 lines, over the 600-line budget of rule scripts-js at scripts\/verify\/agent-command-policy\.js:1\. Fix: split the file by domain/m;

test("--all refuses the 736-line policy from 699d07b1 and names the file, its size and the fix", (t) => {
  const run = runCheck(checkTree(t, { [policyPath]: pastPolicy }), "--all");
  assert.equal(run.status, 1, run.output);
  assert.match(run.output, refusal);
});

test("--all passes the same tree once the file fits its budget, and refuses it one line over", (t) => {
  const lines = pastPolicy.split("\n");
  const atBudget = checkTree(t, { [policyPath]: `${lines.slice(0, 600).join("\n")}\n` });
  assert.equal(runCheck(atBudget, "--all").status, 0);
  const overBudget = checkTree(t, { [policyPath]: `${lines.slice(0, 601).join("\n")}\n` });
  assert.match(runCheck(overBudget, "--all").output, /has 601 lines, over the 600-line budget/);
});

test("--staged refuses a commit that stages the over-budget file and lets an unrelated commit through", (t) => {
  const root = checkTree(t, { [policyPath]: pastPolicy, "scripts/verify/other.js": "module.exports = {};\n" });
  execFileSync("git", ["add", "scripts/verify/other.js"], { cwd: root });
  const unrelated = runCheck(root, "--staged");
  assert.equal(unrelated.status, 0, unrelated.output);
  execFileSync("git", ["add", policyPath], { cwd: root });
  const staged = runCheck(root, "--staged");
  assert.equal(staged.status, 1, staged.output);
  assert.match(staged.output, refusal);
});

test("--staged judges the whole tree when the budgets file is staged", (t) => {
  const root = checkTree(t, { [policyPath]: pastPolicy });
  execFileSync("git", ["add", "scripts/verify/modularity-budgets.json"], { cwd: root });
  assert.match(runCheck(root, "--staged").output, refusal);
});

test("--staged reports the stale baseline entry of a file that git mv moved", (t) => {
  const big = "module.exports = {};\n".repeat(700);
  const budgets = `${JSON.stringify({ rules: [scriptsJsRule], baseline: { "scripts/tools/old.js": { lines: 700, reason: "one table" } } }, null, 2)}\n`;
  const root = checkTree(t, { "scripts/verify/modularity-budgets.json": budgets, "scripts/tools/old.js": big });
  const git = (...args) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@t", ...args], { cwd: root });
  git("add", ".");
  git("commit", "-q", "-m", "base");
  git("mv", "scripts/tools/old.js", "scripts/tools/new.js");
  const run = runCheck(root, "--staged");
  assert.equal(run.status, 1, run.output);
  assert.match(run.output, /the baseline entry for scripts\/tools\/old\.js is stale .* Fix: delete that entry/);
});

test("a stale baseline entry names its line in the budgets file", () => {
  const text = '{\n  "rules": [],\n  "baseline": {\n    "src/Gone.swift": { "lines": 500, "reason": "old" }\n  }\n}\n';
  const config = JSON.parse(text);
  const [line] = findings(config, text, [], null);
  assert.match(line, /^MODULARITY: the baseline entry for src\/Gone\.swift is stale .* at scripts\/verify\/modularity-budgets\.json:4\. Fix: delete that entry/);
});

test("the check passes on today's tree", () => {
  const run = runCheck(path.resolve(__dirname, "../.."), "--all");
  assert.equal(run.status, 0, run.output);
});

// The doc said "현재 예외 8개" and "남은 4개는 모두 ParentodoTests Swift 파일" after the baseline went to 7 entries.
test("modularity-budget.md lists exactly the baseline exceptions with their line counts", () => {
  const repo = path.join(__dirname, "..", "..");
  const { baseline } = JSON.parse(fs.readFileSync(path.join(repo, "scripts/verify/modularity-budgets.json"), "utf8"));
  const doc = fs.readFileSync(path.join(repo, "docs/policies/operations/modularity-budget.md"), "utf8");
  const section = doc.split(/^## /m).find((part) => part.startsWith("현재 예외"));
  assert.ok(section, "the doc has a 현재 예외 section");
  assert.equal(Number(section.match(/^현재 예외 (\d+)개/)[1]), Object.keys(baseline).length, "heading count");
  const rows = [...section.matchAll(/^\| `([^`]+)` \| (\d+) \|/gm)].map(([, file, lines]) => [file, Number(lines)]);
  const expected = Object.entries(baseline).map(([file, entry]) => [file.replace(/^parentodo-ios\//, ""), entry.lines]);
  assert.deepEqual(rows.sort(), expected.sort());
  const swift = expected.filter(([file]) => file.endsWith(".swift")).length;
  assert.match(section, new RegExp(`Swift 파일 ${swift}개`), "the Swift count in the prose");
});
