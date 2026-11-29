const test = require("node:test");
const { git, makeRepo, scenario, swiftTests, jsTests, assertSelfAccepted, assertSelfRefused, A_SWIFT } = require("./review-receipt.fixture.js");

test("self receipt: docs-only change is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/x.md": "# x\n" }));
});

test("self receipt: a sync-docs edit of an existing docs file is accepted", (t) => {
  assertSelfAccepted(scenario(t, { "docs/guide.md": "old\n" }, { "docs/guide.md": "new\n" }));
});

test("self receipt: docs policy and newsletter files are accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/policies/x.md": "# x\n", "docs/newsletter/x.md": "# y\n" }));
});

test("self receipt: a Korean-named docs file is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/뉴스레터/2026-11-15 경쟁사 리포트.md": "내용\n" }));
});

test("self receipt: adding a Swift test is accepted", (t) => {
  assertSelfAccepted(scenario(t, { [A_SWIFT]: swiftTests("alpha") }, { [A_SWIFT]: swiftTests("alpha", "beta") }));
});

test("self receipt: a UI test change is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "parentodo-ios/ParentodoUITests/FlowUITests.swift": swiftTests("flow") }));
});

test("self receipt: a script test that only adds a title is accepted", (t) => {
  assertSelfAccepted(scenario(t, { "scripts/foo.test.js": jsTests("one") }, { "scripts/foo.test.js": jsTests("one", "two") }));
});

test("self receipt: a functions test change is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "functions/test/a.test.js": jsTests("a") }));
});

test("self receipt: moving a test between files keeps its name and is accepted", (t) => {
  assertSelfAccepted(scenario(
    t,
    { "scripts/a.test.js": jsTests("one", "two") },
    { "scripts/a.test.js": jsTests("one"), "scripts/b.test.js": jsTests("two") },
  ));
});

test("self receipt refused: docs mixed with code", (t) => {
  assertSelfRefused(
    scenario(t, null, { "docs/x.md": "# x\n", "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" }),
    "parentodo-ios/Parentodo/Sources/Foo.swift",
  );
});

test("self receipt refused: code only", (t) => {
  assertSelfRefused(scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" }), "Sources/Foo.swift");
});

test("self receipt refused: a script that is not a test", (t) => {
  assertSelfRefused(scenario(t, null, { "scripts/foo.sh": "echo hi\n" }), "scripts/foo.sh");
});


// Issue #137: the Macs' disks ignore case, so docs/y/agents.md is docs/y/AGENTS.md there. A letter outside ASCII, CJK
// and Hangul may fold onto an ASCII one (the Kelvin sign is k), so such a name is not self-eligible either.
test("self receipt refused: a policy name in another case, or a letter outside ASCII, CJK and Hangul (issue #137)", (t) => {
  for (const file of ["docs/y/agents.md", "docs/y/Claude.md", "docs/Agents/x.md", "docs/x/Skills/a.md", "docs/x/.Claude/a.md", "docs/x/s\u212Aills/a.md", "docs/x/caf\u00E9.md", "Docs/x.md"]) {
    assertSelfRefused(scenario(t, null, { [file]: "# x\n" }), file);
  }
});

test("self receipt: docs names that only contain a policy word, or Hangul up to U+D7A3, are accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/plans/agents-notes.md": "# x\n", "docs/plans/hooks-notes.md": "# y\n", "docs/\uD798/\uD7A3.md": "# z\n" }));
});

test("self receipt refused: a .md inside the app bundle sources", (t) => {
  assertSelfRefused(scenario(t, null, { "parentodo-ios/Parentodo/Sources/NOTES.md": "n\n" }), "Sources/NOTES.md");
});

test("self receipt refused: runtime skill content under Skills.skillsbundle", (t) => {
  const file = "parentodo-ios/Parentodo/Resources/Skills.skillsbundle/guide/SKILL.md";
  assertSelfRefused(scenario(t, null, { [file]: "# skill\n" }), file);
});

test("self receipt refused: a .md served from parentodo-web/public", (t) => {
  assertSelfRefused(scenario(t, null, { "parentodo-web/public/terms.md": "t\n" }), "parentodo-web/public/terms.md");
});

test("self receipt refused: moving Sources/Foo.swift to docs/Foo.md deletes a code path", (t) => {
  assertSelfRefused(
    scenario(t, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" },
      { "parentodo-ios/Parentodo/Sources/Foo.swift": null, "docs/Foo.md": "struct Foo {}\n" }),
    "parentodo-ios/Parentodo/Sources/Foo.swift",
  );
});


test("self receipt refused: a gitlink under docs", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "update-index", "--add", "--cacheinfo", `160000,${base},docs/sub`);
  git(repo, "commit", "-q", "-m", "gitlink");
  assertSelfRefused({ repo, base, head: git(repo, "rev-parse", "HEAD") }, "docs/sub");
});

test("self receipt refused: an empty diff", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "commit", "-q", "--allow-empty", "-m", "empty");
  assertSelfRefused({ repo, base, head: git(repo, "rev-parse", "HEAD") });
});
