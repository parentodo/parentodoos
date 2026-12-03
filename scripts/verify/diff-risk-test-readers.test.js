const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { classify } = require("./diff-risk");
const { checkStaged, checkPush } = require("./merge-gate");
const gateStamp = require("./lib/gate-stamp");
const { git, put, here, GATE, repoWithLane } = require("./merge-gate.fixture");

test("schedule-shift-rules.md, which the calendar oracle tests read, classifies full on this tree, not docs", () => {
  const result = classify(["docs/policies/domain/schedule-shift-rules.md"], [], { cwd: path.resolve(__dirname, "../.."), tree: "HEAD" });
  assert.equal(result.tier, "full");
  assert.match(result.reasons[0], /^docs\/policies\/domain\/schedule-shift-rules\.md: read by a test: functions\/test\/calendar-oracle/);
});

function treeOf(files) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "diff-risk-reads-"));
  git(repo, "init", "-q");
  for (const [rel, text] of Object.entries(files)) put(repo, rel, text);
  git(repo, "add", ".");
  git(repo, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "base");
  return { cwd: repo, tree: git(repo, "rev-parse", "HEAD^{tree}") };
}

// Each doc is named by one source alone, so a classifier that drops any one source leaves that doc in the docs tier.
const READ_SOURCES = {
  "scripts/verify/functions-test-deps.txt": "# header\nfunctions/test/a.test.js\tdocs/deps/file.md\nfunctions/test/b.test.js\tdocs/deps-dir/\n",
  "scripts/build/replay-suites.txt": "# in=docs/commented/out.md\nReplayRow seconds=1 \\\n  in=parentodo-ios/Parentodo in=docs/replay/one.md\n",
  "scripts/build/render-suites.txt": "group render\nRenderRow seconds=1 in=docs/render/\n",
  "functions/test/calendar-oracle/oracle.js": 'path.join(ROOT, "docs", "policies", "domain", "oracle-named.md");\n',
  "parentodo-ios/ParentodoTests/PinTests.swift": 'let url = root.appendingPathComponent("docs/a/swift-named.md")\n',
  "parentodo-ios/ParentodoUITests/ShotUITests.swift": 'let name = "uitest-named.md"\n',
  "scripts/tools/calendar-oracle/run.py": 'os.path.join(root, "docs", "python-named.md")\n',
  "scripts/verify/some.test.js": 'const doc = "script-test-named.md";\n',
  "scripts/verify/some.js": 'const doc = "unread.md";\n',
  "functions/src/index.js": 'const doc = "unread.md";\n',
};

test("a doc that a test reads is full: a functions-test-deps.txt path or folder, a suite in= path or folder, a test source that names its file", () => {
  const at = treeOf(READ_SOURCES);
  const expected = {
    "docs/deps/file.md": "functions/test/a.test.js",
    "docs/deps-dir/sub/x.md": "functions/test/b.test.js",
    "docs/replay/one.md": "scripts/build/replay-suites.txt row ReplayRow",
    "docs/render/screens/home.md": "scripts/build/render-suites.txt row RenderRow",
    "docs/policies/domain/oracle-named.md": "functions/test/calendar-oracle/oracle.js",
    "docs/a/swift-named.md": "parentodo-ios/ParentodoTests/PinTests.swift",
    "docs/c/uitest-named.md": "parentodo-ios/ParentodoUITests/ShotUITests.swift",
    "docs/python-named.md": "scripts/tools/calendar-oracle/run.py",
    "docs/script-test-named.md": "scripts/verify/some.test.js",
  };
  for (const [doc, reader] of Object.entries(expected)) {
    assert.deepEqual(classify([doc], [], at).reasons, [doc + ": read by a test: " + reader], doc);
  }
  const all = classify([...Object.keys(expected), "docs/plans/unread.md"], [], at);
  assert.equal(all.tier, "full");
  assert.equal(all.reasons.length, Object.keys(expected).length, "one landing classifies every doc at once");
  for (const doc of ["docs/plans/unread.md", "docs/commented/out.md", "docs/deps-dir.md", "docs/replay/one.md.orig"]) {
    assert.equal(classify([doc], [], at).tier, "docs", doc + " is named by no test, only by non-test sources or a comment");
  }
  const untraced = treeOf({ "scripts/verify/functions-test-deps.txt": "functions/test/a.test.js\t*\n" });
  assert.equal(classify(["docs/plans/unread.md"], [], untraced).tier, "full", "a test whose reads cannot be traced may read any doc");
  const linked = classify(["docs/real.md"], [{ rel: "docs/deps/file.md", target: "../real.md" }], at);
  assert.deepEqual(linked.reasons, ["docs/real.md: read by a test: functions/test/a.test.js (read as docs/deps/file.md through a symlink)"]);
});

test("a doc stays docs when the tree has none of the read sources, and is full when they cannot be read", () => {
  assert.equal(classify(["docs/plans/x.md"], [], treeOf({ "README.md": "x\n" })).tier, "docs");
  const malformed = classify(["docs/plans/x.md"], [], treeOf({ "scripts/verify/functions-test-deps.txt": "functions/test/a.test.js docs/y.md\n" }));
  assert.equal(malformed.tier, "full");
  assert.match(malformed.reasons[0], /^docs\/plans\/x\.md: the files that say which tests read it could not be read \(/);
  const missingTree = classify(["docs/plans/x.md"], [], { cwd: treeOf({ "README.md": "x\n" }).cwd, tree: "0".repeat(40) });
  assert.equal(missingTree.tier, "full");
});

// A docs/policies doc is track B since the two-track flip, and a B range runs the harness gate with no product raise.
// docs/plans stays track A, where the read-by-test raise is what this test proves.
test("the merge gate, its plan and diff-risk.js judge a doc that a test reads as full", () => {
  const source = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "diff-risk-src-")), "a.test.js");
  fs.writeFileSync(source, 'require("node:fs").readFileSync("docs/plans/rules.md");\n');
  const repo = repoWithLane(["docs/plans/rules.md"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js"), "functions/test/a.test.js": source });
  const node = (...args) => spawnSync("node", args, { cwd: repo, encoding: "utf8" });
  const range = node("scripts/verify/diff-risk.js", "--range", "dev/build..lane").stdout;
  assert.match(range, /^DIFF-RISK tier=full files=1$/m);
  assert.match(range, /needs the full gate: docs\/plans\/rules\.md: read by a test: functions\/test\/a\.test\.js$/m);
  const fromSub = (...args) => spawnSync("node", args, { cwd: path.join(repo, "functions"), encoding: "utf8" }).stdout;
  assert.match(fromSub("../scripts/verify/diff-risk.js", "--range", "dev/build..lane"), /^DIFF-RISK tier=full files=1$/m, "run from a subfolder");
  git(repo, "checkout", "-q", "lane");
  // The tier tool rates the doc T0/t0; the merge gate raises it to the full gate for a doc a test reads, and says so.
  const plan = node("scripts/verify/merge-gate.js", "--plan", "dev/build").stdout;
  assert.match(plan, /^TIER=T3$/m);
  assert.match(plan, /^GATE=full$/m);
  assert.match(plan, /read by a test: functions\/test\/a\.test\.js/);
  const sub = fromSub("../scripts/verify/merge-gate.js", "--plan", "dev/build");
  assert.match(sub, /^TIER=T3$/m, "--plan from a subfolder");
  assert.match(sub, /^GATE=full$/m, "--plan from a subfolder");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate: docs\/plans\/rules\.md: read by a test: functions\/test\/a\.test\.js .*No full gate passed/);
  git(repo, "commit", "-qm", "Merge lane");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: docs\/plans\/rules\.md: read by a test: functions\/test\/a\.test\.js/);
  assert.ok(gateStamp.write(repo, "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD"));
  assert.deepEqual(checkPush(repo), []);
});

// Nine README.md files and two Guide.md share a basename, so a test that names only "README.md" names none of them.
test("a basename several tracked files share counts only with its parent folder; a unique basename counts alone", () => {
  const shared = { "docs/README.md": "x\n", "docs/guides/README.md": "x\n", "docs/policies/domain/only-one.md": "x\n" };
  const bare = treeOf({ ...shared, "scripts/verify/a.test.js": 'read("README.md"); read("only-one.md");\n' });
  assert.equal(classify(["docs/README.md"], [], bare).tier, "docs", "bare README.md names neither");
  assert.equal(classify(["docs/guides/README.md"], [], bare).tier, "docs", "bare README.md names neither");
  assert.deepEqual(classify(["docs/policies/domain/only-one.md"], [], bare).reasons, ["docs/policies/domain/only-one.md: read by a test: scripts/verify/a.test.js"]);
  for (const named of ["guides/README.md", "docs/guides/README.md"]) {
    const at = treeOf({ ...shared, "scripts/verify/a.test.js": "read(" + JSON.stringify(named) + ");\n" });
    assert.deepEqual(classify(["docs/guides/README.md"], [], at).reasons, ["docs/guides/README.md: read by a test: scripts/verify/a.test.js"], named);
    assert.equal(classify(["docs/README.md"], [], at).tier, "docs", named + " does not name docs/README.md");
  }
});
