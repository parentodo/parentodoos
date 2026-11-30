const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { code, env, repo, withHelper } = require("./check-doc-line-cites.fixture.js");

// DOC_LINE_DRIFT for a renamed doc read at its landing-side path: it is paired with the doc it was on the landing side,
// read in the landing parent it came from, and judged against that parent's code and files.

// A doc renamed away with the code move and then restored at its old path is the same doc again: its written number
// is judged at the commit that wrote it (round 2 review, finding 1; red at base 07fa0805 too).
test("--all: a written cite in a doc renamed away and restored at its old path fails", (t) => {
  const prose = `${Array.from({ length: 12 }, (_, i) => `prose line ${i} about the guide flow`).join("\n")}\n`;
  const stale = /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/a\.md:1\./;
  for (const { label, rename, restored, restore } of [
    { label: "restored", rename: true, restored: "10", restore: "write" },
    { label: "restored by git checkout", rename: true, restored: "10", restore: "checkout" },
    { label: "control without the rename", rename: false, restored: "10", restore: "write" },
    { label: "restored with the cite fixed", rename: true, restored: "7", restore: "write" },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", prose);
    r.commit("the doc lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", `see src/a.js:10\n${prose}`);
    r.commit("the lane writes a right cite");
    r.put("src/a.js", code(10));
    if (rename) {
      r.sh("mv", "docs/a.md", "docs/c.md");
      r.put("docs/c.md", `see src/a.js:7\n${prose}`);
    } else r.put("notes.txt", "the control commit\n");
    r.commit("the code moves and the doc is renamed away");
    if (restore === "checkout") r.sh("checkout", "HEAD~1", "--", "docs/a.md");
    else r.put("docs/a.md", `see src/a.js:${restored}\n${prose}`);
    r.put("notes2.txt", "the restore step\n");
    r.commit("the doc is restored at its old path");
    const push = r.all();
    assert.equal(push.status, restored === "10" ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (restored === "10") assert.match(push.stdout, stale, label);
  }
});

// A pure rename in one commit and a rewrite in a later one: git diff from the landing base pairs neither, but the
// walk of the push reaches the doc's old path in the landing base (round 2 review, finding 2).
test("--all: an old cite in a doc renamed in one commit and rewritten in a later one fails", (t) => {
  const prose = Array.from({ length: 10 }, (_, i) => `prose ${i}`);
  for (const { label, rename, fixed } of [
    { label: "renamed, then rewritten", rename: true, fixed: false },
    { label: "control without the rename", rename: false, fixed: false },
    { label: "renamed, then rewritten with the cite fixed", rename: true, fixed: true },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", `see src/a.js:10\n${prose.join("\n")}\n`);
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.commit("the code moves");
    const doc = rename ? "docs/b.md" : "docs/a.md";
    if (rename) r.sh("mv", "docs/a.md", doc);
    else r.put("notes.txt", "the control commit\n");
    r.commit("a pure rename");
    r.put(doc, `see src/a.js:${fixed ? 7 : 10}\n${prose.map((line, i) => (i < 6 ? `${line} rewritten` : line)).join("\n")}\n`);
    r.commit("a rewrite of six prose lines");
    const push = r.all();
    assert.equal(push.status, fixed ? 0 : 1, `${label}: ${push.stdout}${push.stderr}`);
    if (!fixed) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: this change moves the text that ${doc.replace(/[./]/g, "\\$&")} cites as src/a\\.js:10 to line 7 of src/a\\.js, at ${doc.replace(/[./]/g, "\\$&")}:1\\.`), label);
  }
});

// The landing-side path pairs a renamed doc only while the base holds the same doc there: dev/build may have put
// another doc at that path, with a number that is right for it (attack on 805afd37, L2d; red at base 07fa0805).
test("--all: a renamed doc is not paired with another doc that the base put at its old path", (t) => {
  const prose = `${Array.from({ length: 12 }, (_, i) => `prose line ${i} about the guide flow`).join("\n")}\n`;
  for (const cite of ["10", "7"]) {
    const r = repo(t);
    r.put("docs/a.md", `see src/a.js:10\n${prose}`);
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("the lane renames the doc");
    r.sh("checkout", "-q", "dev/build");
    r.put("src/a.js", code(10));
    r.put("docs/a.md", "another doc: see src/a.js:10 for line10\nit has nothing else in common\n");
    r.commit("dev/build moves the code and puts another doc at docs/a.md");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "dev/build"], { cwd: r.dir, env });
    r.put("docs/b.md", `see src/a.js:${cite}\n${prose}`);
    r.put("docs/a.md", "another doc: see src/a.js:10 for line10\nit has nothing else in common\n");
    r.put("src/a.js", code(10));
    r.commit("merge dev/build");
    assert.equal(r.sh("rev-list", "--parents", "-n", "1", "HEAD").split(" ").length, 3);
    const push = r.all();
    assert.equal(push.status, cite === "10" ? 1 : 0, `${cite}: ${push.stdout}${push.stderr}`);
    if (cite === "10") assert.match(push.stdout, /DOC_LINE_DRIFT: .*docs\/b\.md cites as src\/a\.js:10.*at docs\/b\.md:1\./);
  }
});

// git merge may carry dev/build's new doc at docs/a.md into the renamed docs/b.md; a later commit then puts the lane's
// stale text back in b.md and the new doc back at a.md. The number b.md shares with that doc is still judged at the
// commit of the push that wrote it (attack on 805afd37, L2d as the harness ran it).
test("--all: a renamed doc whose merge took another doc's text, then got its own back, is judged at its writer", (t) => {
  const prose = `${Array.from({ length: 12 }, (_, i) => `prose line ${i} about the guide flow`).join("\n")}\n`;
  const other = `see src/a.js:10\n${Array.from({ length: 11 }, (_, i) => `zeta line ${i + 1} on another subject`).join("\n")}\n`;
  for (const cite of ["10", "7"]) {
    const r = repo(t);
    r.put("docs/a.md", `see src/a.js:10\n${prose}`);
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("the lane renames the doc");
    r.sh("checkout", "-q", "dev/build");
    r.put("src/a.js", code(10));
    r.put("docs/a.md", other);
    r.commit("dev/build moves the code and puts another doc at docs/a.md");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "merge dev/build", "dev/build");
    r.put("docs/b.md", `see src/a.js:${cite}\n${prose}`);
    r.put("docs/a.md", other);
    r.commit("the lane's doc text back in b.md, the other doc back at a.md");
    const push = r.all();
    assert.equal(push.status, cite === "10" ? 1 : 0, `${cite}: ${push.stdout}${push.stderr}`);
    if (cite === "10") assert.match(push.stdout, /DOC_LINE_DRIFT: .*docs\/b\.md cites as src\/a\.js:10.*at docs\/b\.md:1\./);
  }
});

// A doc dev/build edits at its old path (a typo fix the lane merges) is still the same doc: the landing-side path
// pairs it, and an old cite left stale through a rename and a later rewrite fails (attack on dc5a4d3c, G1).
test("--all: a renamed doc stays paired with its old path after dev/build edits the doc there", (t) => {
  const prose = (rewritten) => Array.from({ length: 12 }, (_, i) => (i < rewritten ? `new rewritten sentence ${i} with other words entirely` : `prose line ${i} about the guide flow`)).join("\n");
  for (const cite of ["10", "7"]) {
    const r = repo(t);
    r.put("docs/a.md", `see src/a.js:10\n${prose(0)}\n`);
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.commit("the code moves");
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("a pure rename");
    r.put("docs/b.md", `see src/a.js:${cite}\n${prose(6)}\n`);
    r.commit("a rewrite of six prose lines");
    r.sh("checkout", "-q", "dev/build");
    r.put("docs/a.md", `see src/a.js:10\n${prose(0).replace("prose line 11 about", "prose line 11 regarding")}\n`);
    r.commit("dev/build fixes a typo in the doc");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "dev/build"], { cwd: r.dir, env });
    r.sh("rm", "-q", "--cached", "--ignore-unmatch", "docs/a.md");
    fs.rmSync(path.join(r.dir, "docs/a.md"), { force: true });
    r.put("docs/b.md", `see src/a.js:${cite}\n${prose(6).replace("prose line 11 about", "prose line 11 regarding")}\n`);
    r.commit("merge dev/build");
    assert.equal(r.sh("rev-list", "--parents", "-n", "1", "HEAD").split(" ").length, 3);
    const push = r.all();
    assert.equal(push.status, cite === "10" ? 1 : 0, `${cite}: ${push.stdout}${push.stderr}`);
    if (cite === "10") assert.match(push.stdout, /DOC_LINE_DRIFT: .*docs\/b\.md cites as src\/a\.js:10.*at docs\/b\.md:1\./);
  }
});

// A renamed doc's old cite is judged at the base and at its writer. When the two disagree (the code moved with the
// rename and moved back later), the check cannot know which one the doc means: it fails by hand, with no Fix that
// would turn a right number wrong (attack on dc5a4d3c, X1).
test("--all: a renamed doc whose code moved and moved back fails by hand, with no automatic Fix", (t) => {
  const r = repo(t);
  r.put("docs/a.md", "see src/a.js:10\np1\np2\np3\np4\np5\np6\n");
  r.commit("a right cite lands");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("src/a.js", code(10));
  r.sh("mv", "docs/a.md", "docs/b.md");
  r.commit("the code moves and the doc is renamed");
  r.put("src/a.js", withHelper(10));
  r.commit("the code moves back");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /at docs\/b\.md:1\. No safe automatic fix/);
  assert.doesNotMatch(push.stdout, /Fix: in docs\/b\.md/);
});

// A doc paired with its landing-side path is read in the landing parent where the push took it, not in the base:
// dev/build may have replaced or deleted the doc at that path (attack on 6376202d, F1s, F2, F2d).
test("--all: a renamed doc is read at the landing parent it came from, whatever dev/build put at its old path", (t) => {
  const prose = `${Array.from({ length: 12 }, (_, i) => `prose line ${i} about the guide flow`).join("\n")}\n`;
  const zeta = (first) => `${first}\n${Array.from({ length: 11 }, (_, i) => `zeta line ${i} on another subject`).join("\n")}\n`;
  const merge = (r) => spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "dev/build"], { cwd: r.dir, env });
  const lane = () => {
    const r = repo(t);
    r.put("docs/a.md", `see src/a.js:10\n${prose}`);
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    return r;
  };
  const devBuild = (r, doc) => {
    r.sh("checkout", "-q", "dev/build");
    if (doc === null) r.sh("rm", "-q", "docs/a.md");
    else r.put("docs/a.md", doc);
    r.commit("dev/build replaces or deletes docs/a.md");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    merge(r);
  };
  for (const doc of [zeta("zeta has no cite"), null]) {
    const r = lane();
    r.put("src/a.js", code(10));
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("the code moves and the doc is renamed (its :10 is now stale)");
    devBuild(r, doc);
    r.put("docs/b.md", `see src/a.js:10\n${prose}`);
    if (doc === null) fs.rmSync(path.join(r.dir, "docs/a.md"), { force: true });
    else r.put("docs/a.md", doc);
    r.commit("merge dev/build");
    const push = r.all();
    assert.equal(push.status, 1, `${doc === null ? "deleted" : "replaced"}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, /DOC_LINE_DRIFT: .*docs\/b\.md cites as src\/a\.js:10.*at docs\/b\.md:1\./);
  }
  const right = lane();
  right.sh("mv", "docs/a.md", "docs/b.md");
  right.commit("the lane renames the doc");
  devBuild(right, zeta("see src/a.js:7"));
  right.put("docs/b.md", `see src/a.js:10\n${prose}`);
  right.put("docs/a.md", zeta("see src/a.js:7"));
  right.commit("merge dev/build: keep b.md and the new a.md");
  right.put("src/a.js", code(10));
  right.put("docs/b.md", `see src/a.js:7\n${prose}`);
  right.sh("rm", "-q", "docs/a.md");
  right.commit("the code moves, b.md follows it to :7, a.md goes");
  const push = right.all();
  assert.equal(push.status, 0, push.stdout + push.stderr);
});

// A doc paired at a landing parent is judged against that parent's code too, not the base's: dev/build may have moved
// the code since and the lane moved it back (attack on 92ad09d6, P1). A doc dev/build deleted at its own path is read
// at the landing parent the same way (P7).
test("--all: a doc read at its landing parent is judged against that parent's code", (t) => {
  const prose = (rewritten) => Array.from({ length: 12 }, (_, i) => (i < rewritten ? `new rewritten sentence ${i} with other words entirely` : `prose line ${i} about the guide flow`)).join("\n");
  const merge = (r) => spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "dev/build"], { cwd: r.dir, env });
  const r = repo(t);
  r.put("docs/a.md", `see src/a.js:10\n${prose(0)}\n`);
  r.commit("a right cite lands");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.sh("mv", "docs/a.md", "docs/b.md");
  r.commit("the lane renames the doc");
  r.put("docs/b.md", `see src/a.js:10\n${prose(6)}\n`);
  r.commit("the lane rewrites it");
  r.sh("checkout", "-q", "dev/build");
  r.put("src/a.js", code(10));
  r.put("docs/a.md", `see src/a.js:7\n${prose(0)}\n`);
  r.commit("dev/build moves the code and fixes its doc");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "lane");
  merge(r);
  r.sh("rm", "-q", "-f", "--ignore-unmatch", "docs/a.md");
  r.put("src/a.js", code(10));
  r.put("docs/b.md", `see src/a.js:7\n${prose(6)}\n`);
  r.commit("merge dev/build");
  r.put("src/a.js", withHelper(10));
  r.put("docs/b.md", `see src/a.js:10\n${prose(6)}\n`);
  r.commit("the lane puts the helper back, and b.md cites line 10 again (right)");
  let push = r.all();
  assert.equal(push.status, 0, push.stdout + push.stderr);

  for (const cite of ["10", "7"]) {
    const d = repo(t);
    d.put("docs/b.md", `see src/a.js:10\n${prose(0)}\n`);
    d.commit("a right cite lands");
    d.sh("update-ref", "refs/heads/dev/build", "HEAD");
    d.sh("checkout", "-q", "-b", "lane");
    d.put("src/a.js", code(10));
    d.put("docs/b.md", `see src/a.js:${cite}\n${prose(0)}\n`);
    d.commit("the lane moves the code");
    d.sh("checkout", "-q", "dev/build");
    d.sh("rm", "-q", "docs/b.md");
    d.commit("dev/build deletes the doc");
    d.sh("update-ref", "refs/heads/dev/build", "HEAD");
    d.sh("checkout", "-q", "lane");
    merge(d);
    d.put("docs/b.md", `see src/a.js:${cite}\n${prose(0)}\n`);
    d.commit("merge dev/build, keep the doc");
    push = d.all();
    assert.equal(push.status, cite === "10" ? 1 : 0, `deleted ${cite}: ${push.stdout}${push.stderr}`);
    if (cite === "10") assert.match(push.stdout, /DOC_LINE_DRIFT: .*docs\/b\.md cites as src\/a\.js:10.*at docs\/b\.md:1\./);
  }
});

// The cited file of a doc read at its landing parent is resolved in that parent, where dev/build may since have
// renamed it (attack on cf7af374, Q1).
test("--all: a doc read at its landing parent resolves its cited file in that parent", (t) => {
  const prose = `${Array.from({ length: 12 }, (_, i) => `prose line ${i} about the guide flow`).join("\n")}\n`;
  for (const cite of ["10", "7"]) {
    const r = repo(t);
    r.put("lib/q.js", withHelper(10));
    r.put("docs/b.md", `see q.js:10\n${prose}`);
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("notes.txt", "the lane\n");
    r.commit("the lane does other work");
    r.sh("checkout", "-q", "dev/build");
    fs.mkdirSync(path.join(r.dir, "src"), { recursive: true });
    r.sh("mv", "lib/q.js", "src/q.js");
    r.put("src/q.js", code(10));
    r.sh("rm", "-q", "docs/b.md");
    r.commit("dev/build renames the cited file, moves its text and deletes the doc");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "dev/build"], { cwd: r.dir, env });
    r.put("docs/b.md", `see q.js:${cite}\n${prose}`);
    r.commit("merge dev/build, keep the doc");
    const push = r.all();
    assert.equal(push.status, cite === "10" ? 1 : 0, `${cite}: ${push.stdout}${push.stderr}`);
    if (cite === "10") assert.match(push.stdout, /DOC_LINE_DRIFT: .*docs\/b\.md cites as q\.js:10.*at docs\/b\.md:1\./);
  }
});
