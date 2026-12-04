const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { laneReport, git, run, makeRepo, record, receiptDir, commitFiles, scenario, recordSelf, forgeSelf, swiftTests, jsTests, assertSelfRefused, A_SWIFT, REVIEWER, AUTHOR, stampReport, storeCopy } = require("./review-receipt.fixture.js");

test("self receipt refused: a removed Swift test", (t) => {
  assertSelfRefused(scenario(t, { [A_SWIFT]: swiftTests("alpha", "beta") }, { [A_SWIFT]: swiftTests("alpha") }), "beta");
});

test("self receipt refused: a renamed Swift test", (t) => {
  assertSelfRefused(scenario(t, { [A_SWIFT]: swiftTests("alpha") }, { [A_SWIFT]: swiftTests("alphaRenamed") }), "alpha");
});

test("self receipt refused: a removed JS test title", (t) => {
  assertSelfRefused(
    scenario(t, { "scripts/foo.test.js": jsTests("one", "two") }, { "scripts/foo.test.js": jsTests("one") }),
    "two",
  );
});

test("self receipt refused: a JS test turned into test.skip", (t) => {
  assertSelfRefused(
    scenario(t, { "scripts/foo.test.js": jsTests("one", "two") }, { "scripts/foo.test.js": 'test("one", () => {});\ntest.skip("two", () => {});\n' }),
    "two",
  );
});

test("self receipt refused: a Swift test switched off with .disabled", (t) => {
  const disabled = swiftTests("alpha", "beta").replace('@Test("beta")', '@Test("beta", .disabled("later"))');
  assertSelfRefused(scenario(t, { [A_SWIFT]: swiftTests("alpha", "beta") }, { [A_SWIFT]: disabled }), "beta");
});

test("self receipt refused: a deleted test file", (t) => {
  assertSelfRefused(scenario(t, { "functions/test/a.test.js": jsTests("a") }, { "functions/test/a.test.js": null }), "a");
});


test("self receipt with a base older than --base judges the landing range, not the receipt range", (t) => {
  const repo = makeRepo(t);
  const receiptBase = git(repo, "rev-parse", "HEAD");
  const code = commitFiles(repo, "code", { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  const docs = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  forgeSelf(repo, receiptBase, docs);

  const landing = run(repo, ["verify", "--base", code, docs]);
  assert.equal(landing.status, 0, "code already on the target line; only the docs commit lands");
  const whole = run(repo, ["verify", docs]);
  assert.notEqual(whole.status, 0, "without --base the receipt's own range includes the code commit");
});

test("an independent receipt is not overwritten by record --self and keeps its kind", (t) => {
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  assert.equal(record(repo, `${base}..${head}`).status, 0);
  assert.equal(recordSelf(repo, `${base}..${head}`).status, 0);
  const independent = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  const self = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.self.json`), "utf8"));
  assert.equal(independent.kind, "independent");
  assert.equal(self.kind, "self");
});

test("an independent REQUEST_CHANGES beats a self APPROVE for a code change", (t) => {
  const { repo, base, head } = scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  assert.equal(record(repo, `${base}..${head}`, "REQUEST_CHANGES").status, 0);
  forgeSelf(repo, base, head);
  const result = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(result.status, 0);
});

test("an independent REQUEST_CHANGES also blocks a self APPROVE for a docs-only change", (t) => {
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  assert.equal(record(repo, `${base}..${head}`, "REQUEST_CHANGES").status, 0);
  const recorded = recordSelf(repo, `${base}..${head}`);
  assert.notEqual(recorded.status, 0, "record --self refuses past a reviewer's rejection");
  assert.match(recorded.stderr, /independent REQUEST_CHANGES receipt/);
  forgeSelf(repo, base, head);
  const result = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(result.status, 0, "a lane may not self-approve past a reviewer's rejection");
  assert.match(result.stderr, /verdict is REQUEST_CHANGES/);
});

test("an independent APPROVE covers a code change even when a bogus self receipt sits beside it", (t) => {
  const { repo, base, head } = scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  forgeSelf(repo, base, head);
  assert.equal(record(repo, `${base}..${head}`).status, 0);
  const result = run(repo, ["verify", "--base", base, head]);
  assert.equal(result.status, 0, result.stderr);
});

test("a legacy receipt with no kind field verifies as independent", (t) => {
  const { repo, base, head } = scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  stampReport(repo, head);
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: REVIEWER, author: AUTHOR, verdict: "APPROVE",
    reportPath: path.join(repo, "report.md"), reportSha256: storeCopy(repo, path.join(repo, "report.md")),
    laneReportPath: laneReport(repo, head), laneReportSha256: storeCopy(repo, laneReport(repo, head)),
    laneStatus: `Lane-Status: DONE-VERIFIED head=${head} executed=4`, recordedAt: new Date().toISOString(),
  }, null, 2));
  assert.equal(run(repo, ["verify", "--base", base, head]).status, 0);
  assert.equal(run(repo, ["verify-report", head]).status, 0);
});

test("a self receipt merged into a docs-only parent covers the merge commit", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const laneHead = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "fix/lane");
  const merged = run(repo, ["verify", "HEAD"]);
  assert.equal(merged.status, 0, merged.stderr);
  assert.match(merged.stdout, /covers merged parent/);
});

test("a self receipt over a code lane does not cover its merge commit", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const laneHead = commitFiles(repo, "code", { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  forgeSelf(repo, base, laneHead);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "fix/lane");
  assert.notEqual(run(repo, ["verify", "HEAD"]).status, 0);
});

test("record --self refuses without a report like any record", (t) => {
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  const result = run(repo, ["record", "--self", "--range", `${base}..${head}`, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "nope.md")]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /report path does not exist/);
});

test("self receipt refused: a one-line @Test func deleted from a test-only lane", (t) => {
  const before = "struct S {\n    @Test func alpha() {\n    }\n    @Test func beta() {\n    }\n}\n";
  assertSelfRefused(scenario(t, { [A_SWIFT]: before }, { [A_SWIFT]: "struct S {\n    @Test func alpha() {\n    }\n}\n" }), "beta");
});

const PLAIN = 'const assert = require("node:assert");\nassert.equal(1, 1);\n';
const TEST_FILES = [
  "scripts/review/plain.test.js",
  "functions/test/helper.js",
  "parentodo-ios/ParentodoTests/Plain.swift",
  "parentodo-ios/ParentodoUITests/Plain.swift",
];

for (const file of TEST_FILES) {
  test(`self receipt refused: deleting ${file} with no test titles`, (t) => {
    assertSelfRefused(scenario(t, { [file]: PLAIN }, { [file]: null }), file);
  });

  test(`self receipt refused: renaming ${file} with no test titles`, (t) => {
    const moved = file.replace(/(\.[a-z]+)$/, "Moved$1");
    assertSelfRefused(scenario(t, { [file]: PLAIN }, { [file]: null, [moved]: PLAIN }), file);
  });

  test(`self receipt allowed: adding then editing ${file}`, (t) => {
    const added = scenario(t, null, { [file]: PLAIN });
    assert.equal(recordSelf(added.repo, `${added.base}..${added.head}`).status, 0);
    const edited = scenario(t, { [file]: PLAIN }, { [file]: `${PLAIN}assert.ok(true);\n` });
    const result = recordSelf(edited.repo, `${edited.base}..${edited.head}`);
    assert.equal(result.status, 0, result.stderr);
  });
}
