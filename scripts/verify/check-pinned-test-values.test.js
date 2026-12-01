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

// Fix round 1 (review findings 3, 4, 8, 7).
test("a range git cannot read fails closed with a plain fix", (t) => {
  const { dir } = repo(t);
  const bad = run(dir, ["--range", "nosuchref..HEAD"]);
  assert.equal(bad.code, 1);
  assert.match(bad.lines[0], /^TEST_PINNED_VALUE: cannot compute the commit range .* Fix: run 'git fetch origin dev\/build'/);
  // The temp repo has only main and HEAD is its tip. Since review r3 of split-equivalence-early a ref never vouches
  // for HEAD itself, so there is no base and the check fails closed.
  const none = run(dir, ["--all"]);
  assert.equal(none.code, 1);
  assert.match(none.lines[0], /cannot compute the commit range \(HEAD is the tip of main and no remote side of the push is known\)/);
});

// Review r2 of split-equivalence-early: origin/dev/build won over a newer local dev/build, so --all also judged
// commits that had already landed. Only the lane's own commits are in the range.
test("--all starts at the newer of dev/build and origin/dev/build", (t) => {
  const { dir, g, full } = repo(t);
  g("update-ref", "refs/remotes/origin/dev/build", "HEAD");
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("commit", "-qam", "landed without a node");
  g("update-ref", "refs/heads/dev/build", "HEAD");
  fs.writeFileSync(path.join(dir, "README.md"), "lane\n");
  g("add", ".");
  g("commit", "-qm", "lane");
  const r = run(dir, ["--all"]);
  assert.equal(r.code, 0, r.lines.join("\n"));
  g("update-ref", "-d", "refs/heads/dev/build");
  g("update-ref", "refs/heads/dev/build", "HEAD~2");
  g("update-ref", "refs/remotes/origin/dev/build", "HEAD~1");
  assert.equal(run(dir, ["--all"]).code, 0, "a newer origin/dev/build wins over a stale local one");
});

// Review r3 of split-equivalence-early: a push of dev/build compared HEAD with itself, so a pinned change with no
// Figma node passed (the origin-first checker before this branch refused it).
test("--all on a push of dev/build judges the commits the remote side lacks", (t) => {
  const { dir, g, full } = repo(t);
  const remote = g("rev-parse", "HEAD").trim();
  g("update-ref", "refs/remotes/origin/dev/build", remote);
  g("checkout", "-q", "-b", "dev/build");
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("commit", "-qam", "a local merge without a node");
  const pushed = run(dir, ["--all"], { PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: remote });
  assert.equal(pushed.code, 1, pushed.lines.join("\n"));
  assert.match(pushed.lines[0], /^TEST_PINNED_VALUE: /);
  assert.doesNotMatch(pushed.lines[0], /cannot compute/);
  const plain = run(dir, ["--all"]);
  assert.equal(plain.code, 1, plain.lines.join("\n"));
  assert.doesNotMatch(plain.lines[0], /cannot compute/);
});

// 2026-11-27: a lane push whose head was the local dev/build tip was judged from a stale origin/dev/build, so commits
// that had already landed were judged again. Pre-push sets PARENTODO_PUSH_REF to the lane ref and PARENTODO_PUSH_BASE
// to "".
const LANE_PUSH = { PARENTODO_PUSH_REF: "refs/heads/integ/train", PARENTODO_PUSH_BASE: "" };
for (const landed of [true, false]) {
  test(`--all on a lane push ${landed ? "whose head is the local dev/build tip judges no landed commit" : "of a head that has not landed judges its commits"}`, (t) => {
    const { dir, g, full } = repo(t);
    const stale = g("rev-parse", "HEAD").trim();
    g("update-ref", "refs/remotes/origin/dev/build", stale);
    fs.writeFileSync(full, "let width: CGFloat = 390\n");
    g("commit", "-qam", "a pinned change without a node");
    g("update-ref", "refs/heads/dev/build", landed ? "HEAD" : stale);
    const pushed = run(dir, ["--all"], LANE_PUSH);
    if (landed) {
      assert.equal(pushed.code, 0, pushed.lines.join("\n"));
      assert.deepEqual(pushed.lines, []);
    } else {
      assert.equal(pushed.code, 1, pushed.lines.join("\n"));
      assert.match(pushed.lines[0], /^TEST_PINNED_VALUE: /);
      assert.doesNotMatch(pushed.lines[0], /cannot compute/);
    }
  });
}

test("--all with no dev/build or main to compare with fails closed", (t) => {
  const { dir, g } = repo(t);
  g("branch", "-m", "work");
  const r = run(dir, ["--all"]);
  assert.equal(r.code, 1);
  assert.match(r.lines[0], /cannot compute the commit range/);
});

test("a range that looks like a git option is refused", (t) => {
  const { dir } = repo(t);
  const r = run(dir, ["--range", "--output=/tmp/x"]);
  assert.equal(r.code, 1);
  assert.match(r.lines[0], /is not a BASE\.\.HEAD range/);
});

test("a changed tolerance literal does not hide a changed pinned value", () => {
  const diff = (a, b) => ["diff --git a/" + PINNED + " b/" + PINNED, "+++ b/" + PINNED, "@@ -1 +1 @@", "-" + a, "+" + b].join("\n");
  const changes = pinnedChanges(diff("XCTAssertEqual(frame.width, 343, accuracy: 0.5)", "XCTAssertEqual(frame.width, 351, accuracy: 0.5)"));
  assert.equal(changes.length, 1);
  assert.equal(changes[0].old, "343");
  assert.equal(changes[0].next, "351");
  assert.deepEqual(pinnedChanges(diff("XCTAssertEqual(w, 343, accuracy: 0.5)", "XCTAssertEqual(w, 343, accuracy: 1.5)")), []);
});

test("a name that merely contains timeout is still a design value", () => {
  const diff = ["diff --git a/" + PINNED + " b/" + PINNED, "+++ b/" + PINNED, "@@ -1 +1 @@", "-let timeoutPadding: CGFloat = 16", "+let timeoutPadding: CGFloat = 24"].join("\n");
  assert.equal(pinnedChanges(diff).length, 1);
  const real = ["diff --git a/" + PINNED + " b/" + PINNED, "+++ b/" + PINNED, "@@ -1 +1 @@", "-wait(timeout: 5)", "+wait(timeout: 9)"].join("\n"); // bound-ok: fixture diff text
  assert.deepEqual(pinnedChanges(real), []);
});

test("backstop: a staged env var does not hide a commit that lacks a Figma-Node line", (t) => {
  const { dir, g, full } = repo(t);
  g("checkout", "-q", "-b", "lane");
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("add", ".");
  assert.equal(run(dir, ["--staged"], { PARENTODO_FIGMA_NODE: "1:2" }).code, 0);
  g("commit", "-q", "-m", "test(ds): expect 390");
  assert.equal(run(dir, ["--range", "main..lane"]).code, 1);
});

test("--all on today's tree passes", () => {
  assert.equal(main(["--all"], {}, () => {}), 0);
});

const STAGED_CONFIG = {
  "diff.external": () => [["diff.external", "true"]],
  "diff.noprefix": () => [["diff.noprefix", "true"]],
  "diff.dstPrefix": () => [["diff.dstPrefix", "new/"]],
  "core.attributesFile with -diff": (dir) => [["core.attributesFile", attributesFile(dir, "*.swift -diff")]],
  "a textconv driver": (dir) => [["core.attributesFile", attributesFile(dir, "*.swift diff=blank")], ["diff.blank.textconv", "true"]],
};

function attributesFile(dir, line) {
  const file = path.join(dir, ".git", "test-attributes");
  fs.writeFileSync(file, line + "\n");
  return file;
}

for (const [key, entries] of Object.entries(STAGED_CONFIG)) {
  for (const source of ["repo", "global"]) {
    test(`git config (${source}): ${key} hides no staged pinned value`, (t) => {
      const { dir, g, full } = repo(t);
      fs.writeFileSync(full, "let width: CGFloat = 390\n");
      g("add", ".");
      const config = entries(dir);
      const global = path.join(dir, ".git", "test-global-config");
      for (const [k, v] of config) g("config", ...(source === "repo" ? [] : ["--file", global]), k, v);
      const old = process.env.GIT_CONFIG_GLOBAL;
      if (source === "global") process.env.GIT_CONFIG_GLOBAL = global;
      t.after(() => {
        if (old === undefined) delete process.env.GIT_CONFIG_GLOBAL;
        else process.env.GIT_CONFIG_GLOBAL = old;
      });
      const blocked = run(dir, ["--staged"]);
      assert.equal(blocked.code, 1, blocked.lines.join("\n"));
      assert.match(blocked.lines[0], /402 -> 390/);
    });
  }
}

test("a pure rename of a pinned test file changes no pinned value, staged or committed", (t) => {
  const { dir, g, full } = repo(t);
  g("checkout", "-q", "-b", "lane");
  g("mv", PINNED, PINNED.replace("BottomSheet", "Sheet"));
  for (const renames of ["true", "false"]) {
    g("config", "diff.renames", renames);
    assert.equal(run(dir, ["--staged"]).code, 0, "diff.renames=" + renames);
  }
  g("commit", "-q", "-m", "test: rename");
  assert.deepEqual(run(dir, ["--range", "main..lane", "--count"]).lines, ["0"]);
  assert.equal(run(dir, ["--range", "main..lane"]).code, 0);
  assert.ok(!fs.existsSync(full));
});

for (const name of ["Home RenderTests.swift", "HömeRenderTests.swift", 'Quote"RenderTests.swift']) {
  test(`--staged and --count list a pinned value change in "${name}"`, (t) => {
    const { dir, g } = repo(t);
    const odd = path.join(dir, "parentodo-ios/ParentodoTests/RenderTests", name);
    fs.mkdirSync(path.dirname(odd), { recursive: true });
    fs.writeFileSync(odd, "let width: CGFloat = 402\n");
    g("add", ".");
    g("commit", "-q", "-m", "add");
    g("checkout", "-q", "-b", "lane");
    fs.writeFileSync(odd, "let width: CGFloat = 390\n");
    g("add", ".");
    const blocked = run(dir, ["--staged"]);
    assert.equal(blocked.code, 1, blocked.lines.join("\n"));
    assert.ok(blocked.lines[0].includes(name), blocked.lines[0]);
    g("commit", "-q", "-m", "test: 390");
    assert.deepEqual(run(dir, ["--range", "main..lane", "--count"]).lines, ["1"]);
  });
}

test("--count counts a pinned value a merge commit changes", (t) => {
  const { dir, g, full } = repo(t);
  g("checkout", "-q", "-b", "side");
  fs.writeFileSync(path.join(dir, "side.md"), "x\n");
  g("add", ".");
  g("commit", "-q", "-m", "side");
  g("checkout", "-q", "-b", "lane", "main");
  fs.writeFileSync(path.join(dir, "lane.md"), "y\n");
  g("add", ".");
  g("commit", "-q", "-m", "lane");
  g("merge", "-q", "--no-ff", "--no-commit", "side");
  fs.writeFileSync(full, "let width: CGFloat = 390\n");
  g("add", ".");
  g("commit", "-q", "-m", "merge side");
  assert.deepEqual(run(dir, ["--range", "main..lane", "--count"]).lines, ["1"]);
});

test("an added line that starts with ++ in a pinned file hides no later change of that file", (t) => {
  const { dir, g, full } = repo(t);
  fs.writeFileSync(full, "/*\nnote\n*/\nlet width: CGFloat = 402\n");
  g("commit", "-q", "-am", "comment");
  g("checkout", "-q", "-b", "lane");
  fs.writeFileSync(full, "/*\n++ note\n*/\nlet width: CGFloat = 390\n");
  g("add", ".");
  assert.equal(run(dir, ["--staged"]).code, 1);
  g("commit", "-q", "-m", "test: 390");
  assert.deepEqual(run(dir, ["--range", "main..lane", "--count"]).lines, ["1"]);
});
