const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const { pinnedChanges, hasFigmaNode, literals, main } = require("./check-pinned-test-values.js");

const FIXTURE = path.join(__dirname, "fixtures", "pinned-values-948b9395.diff");
const PINNED = "parentodo-ios/ParentodoTests/RenderTests/BottomSheetSideInsetTests.swift";

// 948b9395 changed a pinned width from 402 to 390 and 430 and added many more pinned sizes with no
// Figma node. The fixture is that commit's diff (git show -U0).
test("948b9395: the 402 -> 390 change is listed with file, line, old and new", () => {
  const changes = pinnedChanges(fs.readFileSync(FIXTURE, "utf8"));
  const width = changes.find((c) => c.old === "402");
  assert.deepEqual(width, { file: PINNED, line: 24, old: "402", next: "390" });
  assert.ok(changes.some((c) => c.next === "430"));
  assert.ok(changes.length >= 10);
});

test("a hex color change is listed, a renamed line with the same numbers is not", () => {
  const diff = [
    "diff --git a/" + PINNED + " b/" + PINNED,
    "+++ b/" + PINNED,
    "@@ -5 +5 @@",
    '-    #expect(pixel == 0xFFAA00)',
    '+    #expect(pixel == 0xFFAA01)',
    "@@ -9 +9 @@",
    "-    let width: CGFloat = 390",
    "+    let renderedWidth: CGFloat = 390",
  ].join("\n");
  const changes = pinnedChanges(diff);
  assert.equal(changes.length, 1);
  assert.equal(changes[0].old, "0xffaa00");
  assert.equal(changes[0].next, "0xffaa01");
});

test("files outside the pinned render and token tests are not listed", () => {
  const other = "parentodo-ios/ParentodoTests/FamilyDataStoreTests.swift";
  const diff = ["diff --git a/" + other + " b/" + other, "+++ b/" + other, "@@ -1 +1 @@", "-let a = 5", "+let a = 6"].join("\n");
  assert.deepEqual(pinnedChanges(diff), []);
});

test("timing numbers in render tests are not design values", () => {
  const diff = ["diff --git a/" + PINNED + " b/" + PINNED, "+++ b/" + PINNED, "@@ -1 +1 @@", "-try await Task.sleep(for: .milliseconds(300))", "+try await Task.sleep(for: .milliseconds(500))"].join("\n");
  assert.deepEqual(pinnedChanges(diff), []);
});

test("literals ignore strings, comments, 0 and 1", () => {
  assert.deepEqual(literals('Case(name: "390pt", width: 0) // was 402'), []);
  assert.deepEqual(literals("width: 390, color: 0xFF00AA"), ["0xff00aa", "390"]);
});

test("Figma-Node line forms", () => {
  assert.ok(hasFigmaNode("fix: pin\n\nFigma-Node: 123:456\n"));
  assert.ok(hasFigmaNode("x\n\nFigma-Node: https://www.figma.com/design/AbC/Parentodo?node-id=123-456&t=1"));
  assert.ok(hasFigmaNode("Figma: 12-34"));
  assert.ok(!hasFigmaNode("test(ds): expect sheet content offset by each side's own safe area"));
  assert.ok(!hasFigmaNode("Figma-Node: n/a"));
  assert.ok(!hasFigmaNode("see the Figma file"));
});

function repo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "pinned-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const g = (...a) => execFileSync("git", a, { cwd: dir, encoding: "utf8" });
  g("init", "-q", "-b", "main");
  g("config", "user.email", "t@t");
  g("config", "user.name", "t");
  const full = path.join(dir, PINNED);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, "let width: CGFloat = 402\n");
  g("add", ".");
  g("commit", "-q", "-m", "base");
  return { dir, g, full };
}

function run(dir, argv, env = {}) {
  const old = process.env.PARENTODO_CHECK_ROOT;
  process.env.PARENTODO_CHECK_ROOT = dir;
  delete require.cache[require.resolve("./check-pinned-test-values.js")];
  const fresh = require("./check-pinned-test-values.js");
  const lines = [];
  const code = fresh.main(argv, env, (l) => lines.push(l));
  if (old === undefined) delete process.env.PARENTODO_CHECK_ROOT;
  else process.env.PARENTODO_CHECK_ROOT = old;
  return { code, lines };
}

test("--staged blocks a changed pinned value until a Figma node is named", (t) => {
  const { dir, g, full } = repo(t);
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("add", ".");
  const blocked = run(dir, ["--staged"]);
  assert.equal(blocked.code, 1);
  assert.match(blocked.lines[0], /^TEST_PINNED_VALUE: .*402 -> 390.* at parentodo-ios\/.*BottomSheetSideInsetTests\.swift:1\. Fix: .*Figma-Node: 123:456/);
  assert.equal(run(dir, ["--staged"], { PARENTODO_FIGMA_NODE: "123:456" }).code, 0);
  assert.equal(run(dir, ["--staged"], { PARENTODO_FIGMA_NODE: "later" }).code, 1);
});

test("--commit-msg checks the message the commit will have", (t) => {
  const { dir, g, full } = repo(t);
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("add", ".");
  const msg = path.join(dir, "MSG");
  fs.writeFileSync(msg, "fix: width\n\n# Figma-Node: 1:2 (a git comment line)\n");
  assert.equal(run(dir, ["--commit-msg", msg]).code, 1);
  fs.writeFileSync(msg, "fix: width\n\nFigma-Node: 1:2\n");
  assert.equal(run(dir, ["--commit-msg", msg]).code, 0);
});

test("--range blocks a commit without a node, --count reports it, a plain commit passes", (t) => {
  const { dir, g, full } = repo(t);
  g("checkout", "-q", "-b", "lane");
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("commit", "-q", "-am", "test(ds): expect 390");
  const blocked = run(dir, ["--range", "main..lane"]);
  assert.equal(blocked.code, 1);
  assert.match(blocked.lines[0], /Commit [0-9a-f]{8}:/);
  assert.deepEqual(run(dir, ["--range", "main..lane", "--count"]).lines, ["1"]);
  g("commit", "-q", "--amend", "-m", "test(ds): expect 390\n\nFigma-Node: 9:9");
  assert.equal(run(dir, ["--range", "main..lane"]).code, 0);
  fs.writeFileSync(path.join(dir, "README.md"), "x\n");
  g("add", ".");
  g("commit", "-q", "-m", "docs: readme");
  assert.deepEqual(run(dir, ["--range", "main..lane", "--count"]).lines, ["1"]);
});

test("--all on today's tree passes", () => {
  assert.equal(main(["--all"], {}, () => {}), 0);
});
