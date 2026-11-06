const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { globToRegExp, measure, validateBaseline, staleBaselineEntries } = require("./check-modularity.js");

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
