const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { emptyGlobRules, globToRegExp, measure, validateBaseline, staleBaselineEntries, coverageReport, formatCoverage } = require("./check-modularity.js");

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
