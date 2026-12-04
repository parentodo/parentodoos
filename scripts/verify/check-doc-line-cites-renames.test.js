const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { code, env, failsInEveryMode, landedCite, renamedStale, repo } = require("./check-doc-line-cites.fixture.js");

// DOC_LINE_DRIFT for a doc the push renames, copies, moves away or restores: the base doc is read at its old path, and
// the writer of a number is followed through the doc's paths in every commit and merge parent of the push.

// A doc renamed (git mv) with or after the move of the code it cites: the base doc is read at its old path.
test("--all, --staged and --commit: a doc renamed with or after the move of its cited code fails", (t) => {
  const renamedStale = /DOC_LINE_DRIFT: this change moves the text that docs\/b\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/b\.md:1\./;
  const landedCite = () => {
    const r = repo(t);
    r.put("docs/a.md", "see src/a.js:10\n");
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    return r;
  };
  const run = (r, ...args) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", ...args], { cwd: r.dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  for (const label of ["with", "after"]) {
    const r = landedCite();
    r.put("src/a.js", code(10));
    if (label === "after") r.commit("the code moves");
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.sh("add", "-A");
    if (label === "with") {
      const staged = run(r, "--staged");
      assert.equal(staged.status, 1, `staged: ${staged.stdout}${staged.stderr}`);
      assert.match(staged.stdout, renamedStale, "staged");
    }
    r.commit(`the doc is renamed ${label} the code move`);
    const push = r.all();
    assert.equal(push.status, 1, `${label}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, renamedStale, label);
    const replay = run(r, "--commit", "HEAD");
    if (label === "with") {
      assert.equal(replay.status, 1, `commit: ${replay.stdout}${replay.stderr}`);
      assert.match(replay.stdout, renamedStale, "commit");
    }
  }
  const followed = landedCite();
  followed.put("src/a.js", code(10));
  followed.sh("mv", "docs/a.md", "docs/b.md");
  followed.put("docs/b.md", "see src/a.js:7\n");
  followed.commit("the doc is renamed and its cite follows the code");
  const push = followed.all();
  assert.equal(push.status, 0, push.stdout + push.stderr);
});

// A number the push wrote, in a doc the push then renames (git mv) with or after the move of its code: the writer is
// looked up through the doc's old path, so it is the commit that wrote the number, not the rename (review B, B2, B3).
test("--all: a cite the push wrote, in a doc renamed with or after its code move, fails", (t) => {
  const stale = /DOC_LINE_DRIFT: this change moves the text that docs\/b\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/b\.md:1\./;
  const prose = "p1\np2\np3\np4\np5\n";
  const cases = [
    { label: "with, paired over the push", base: prose, written: `see src/a.js:10\n${prose}`, order: "with" },
    { label: "with, base doc rewritten", base: "y\n", written: "see src/a.js:10\n", order: "with" },
    { label: "after, base doc rewritten", base: "y\n", written: "see src/a.js:10\n", order: "after" },
  ];
  for (const { label, base, written, order } of cases) {
    for (const rename of [true, false]) {
      const r = repo(t);
      r.put("docs/a.md", base);
      r.commit("the doc lands");
      r.sh("update-ref", "refs/heads/dev/build", "HEAD");
      r.sh("checkout", "-q", "-b", "lane");
      r.put("docs/a.md", written);
      r.commit("the lane writes a right cite");
      r.put("src/a.js", code(10));
      if (order === "after") r.commit("the code moves");
      if (rename) r.sh("mv", "docs/a.md", "docs/b.md");
      else r.put("notes.txt", "the control commit\n");
      r.commit(order === "after" ? "the doc is renamed" : "the code moves and the doc is renamed");
      const push = r.all();
      assert.equal(push.status, 1, `${label}, rename ${rename}: ${push.stdout}${push.stderr}`);
      if (rename) assert.match(push.stdout, stale, label);
    }
  }
  const followed = repo(t);
  followed.sh("checkout", "-q", "-b", "lane");
  followed.put("docs/a.md", "see src/a.js:10\n");
  followed.commit("the lane writes a right cite");
  followed.put("src/a.js", code(10));
  followed.sh("mv", "docs/a.md", "docs/b.md");
  followed.put("docs/b.md", "see src/a.js:7\n");
  followed.commit("the code moves, the doc is renamed and its cite follows");
  const push = followed.all();
  assert.equal(push.status, 0, push.stdout + push.stderr);
});

// diff.renameLimit in the user's config must not switch rename pairing off (git says so only on stderr) (review D).
test("--staged, --all and --commit: a renamed doc is paired whatever diff.renameLimit says", (t) => {
  const r = landedCite(t);
  r.put("notes1.txt", "n1\nn2\nn3\nn4\n");
  r.commit("notes");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("config", "diff.renameLimit", "1");
  r.put("src/a.js", code(10));
  r.sh("mv", "docs/a.md", "docs/b.md");
  r.put("docs/b.md", "see src/a.js:10\nmore\n");
  r.sh("mv", "notes1.txt", "notes2.txt");
  r.put("notes2.txt", "n1\nn2\nn3\nn4\nn5\n");
  r.sh("add", "-A");
  failsInEveryMode(r, renamedStale, "renameLimit 1");
});

// A doc moved away with a new file (a stub) written at its old path: the moved doc is paired as a copy (review C).
test("--staged, --all and --commit: a doc moved away with a stub left at its old path fails", (t) => {
  const r = landedCite(t);
  r.put("src/a.js", code(10));
  r.sh("mv", "docs/a.md", "docs/b.md");
  r.put("docs/a.md", "moved to docs/b.md\n");
  r.sh("add", "-A");
  failsInEveryMode(r, renamedStale, "stub");
});

// The writer of a number is followed through any old path, also one that is not a cite doc (docs/archive/**, a
// non-docs folder) (attack on 9981a635, A1, A1b). A new doc at a path an older doc left is read as that doc again, so
// a right number the older doc also had stays red by hand: the price of catching a doc restored at its old path
// (round 2 review, finding 1).
test("--all: a written cite is followed through non-doc paths, and a doc at a reused path is read as the old one", (t) => {
  const stale = /DOC_LINE_DRIFT: this change moves the text that docs\/b\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/b\.md:1\./;
  for (const via of ["docs/archive/a.md", "notes/a.md"]) {
    const r = repo(t);
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", "see src/a.js:10\n");
    r.commit("the lane writes a right cite");
    r.put("src/a.js", code(10));
    fs.mkdirSync(path.join(r.dir, path.dirname(via)), { recursive: true });
    r.sh("mv", "docs/a.md", via);
    r.commit(`the code moves and the doc moves to ${via}`);
    r.sh("mv", via, "docs/b.md");
    r.commit("the doc comes back as docs/b.md");
    const push = r.all();
    assert.equal(push.status, 1, `${via}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, stale, via);
  }
  const reused = repo(t);
  reused.sh("checkout", "-q", "-b", "lane");
  reused.put("docs/a.md", "see src/a.js:10\np1\np2\np3\np4\np5\np6\n");
  reused.commit("doc1 writes a right cite");
  reused.put("src/a.js", code(10));
  reused.sh("mv", "docs/a.md", "docs/b.md");
  reused.put("docs/b.md", "see src/a.js:7\np1\np2\np3\np4\np5\np6\n");
  reused.commit("the code moves, doc1 is renamed and its cite follows");
  reused.sh("mv", "docs/b.md", "docs/c.md");
  reused.commit("doc1 moves on");
  reused.put("docs/b.md", "doc2 see src/a.js:10\n");
  reused.commit("doc2 at doc1's old path cites the new line 10");
  const push = reused.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /at docs\/b\.md:1\. No safe automatic fix: check this cite by hand/);
  // A train merges a lane that wrote the cite and renamed its doc, after another lane moved the code: the merge adds
  // docs/b.md against its first parent, and the walk goes on into the lane.
  const train = repo(t);
  train.sh("checkout", "-q", "-b", "mover");
  train.put("src/a.js", code(10));
  train.commit("another lane moves the code");
  train.sh("checkout", "-q", "-b", "lane", "dev/build");
  train.put("docs/a.md", "see src/a.js:10\n");
  train.commit("the lane writes a right cite on its tree");
  train.sh("mv", "docs/a.md", "docs/b.md");
  train.commit("the lane renames the doc");
  train.sh("checkout", "-q", "-b", "integ", "dev/build");
  for (const lane of ["mover", "lane"]) train.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", `merge ${lane}`, lane);
  const trainPush = train.all();
  assert.equal(trainPush.status, 1, trainPush.stdout + trainPush.stderr);
  assert.match(trainPush.stdout, stale, "train");
});

// The doc's paths are walked per commit through every parent, so a train that merges the renaming lane first, a side
// branch that adds another file at the doc's path, and a doc deleted and added again keep the writer (attack on
// 230f6cbc, T13a, T2b, T3).
test("--all: the writer of a cite is found through merges, beside another branch's add, and past a delete", (t) => {
  const stale = (doc) => new RegExp(`DOC_LINE_DRIFT: this change moves the text that docs/${doc}\\.md cites as src/a\\.js:10 to line 7 of src/a\\.js, at docs/${doc}\\.md:1\\.`);
  const merge = (r, branch, ...flags) => r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", ...flags, "-m", `merge ${branch}`, branch);
  const prose = Array.from({ length: 12 }, (_, i) => `prose line ${i} about the guide flow`).join("\n");
  const train = repo(t);
  train.put("docs/a.md", `y\n${prose}\n`);
  train.commit("the doc lands");
  train.sh("update-ref", "refs/heads/dev/build", "HEAD");
  train.sh("checkout", "-q", "-b", "mover");
  train.put("src/a.js", code(10));
  train.sh("mv", "docs/a.md", "docs/b.md");
  train.commit("a lane moves the code and renames the doc");
  train.sh("checkout", "-q", "-b", "writer", "dev/build");
  train.put("docs/a.md", `see src/a.js:10\n${prose}\n`);
  train.commit("another lane writes a right cite on its tree");
  train.sh("checkout", "-q", "-b", "integ", "dev/build");
  merge(train, "mover");
  merge(train, "writer");
  let push = train.all();
  assert.equal(push.status, 1, `train: ${push.stdout}${push.stderr}`);
  assert.match(push.stdout, stale("b"), "train");

  const side = repo(t);
  side.sh("checkout", "-q", "-b", "other");
  side.put("docs/b.md", "an unrelated doc\n");
  side.commit("another branch adds its own docs/b.md");
  side.sh("checkout", "-q", "-b", "lane", "dev/build");
  side.put("docs/a.md", "see src/a.js:10\n");
  side.commit("the lane writes a right cite");
  side.put("src/a.js", code(10));
  side.sh("mv", "docs/a.md", "docs/b.md");
  side.commit("the code moves and the doc is renamed");
  merge(side, "other", "-X", "ours");
  push = side.all();
  assert.equal(push.status, 1, `side: ${push.stdout}${push.stderr}`);
  assert.match(push.stdout, stale("b"), "side");

  for (const cite of ["10", "7"]) {
    const back = repo(t);
    back.sh("checkout", "-q", "-b", "lane");
    back.put("docs/a.md", "see src/a.js:10\n");
    back.commit("the lane writes a right cite");
    back.sh("rm", "-q", "docs/a.md");
    back.commit("the doc is deleted");
    back.put("src/a.js", code(10));
    back.commit("the code moves");
    back.put("docs/a.md", `see src/a.js:${cite}\n`);
    back.commit("the doc comes back");
    push = back.all();
    assert.equal(push.status, cite === "10" ? 1 : 0, `back ${cite}: ${push.stdout}${push.stderr}`);
    if (cite === "10") assert.match(push.stdout, stale("a"), "back");
  }
});

// A root commit inside the push (an unrelated history merged in) has no parent to diff against (attack on the walk,
// "orphan merge": exit 2).
test("--all: a push that merges an unrelated history still judges a written cite", (t) => {
  const r = repo(t);
  r.sh("checkout", "-q", "--orphan", "unrelated");
  r.sh("rm", "-rq", "--cached", ".");
  for (const file of fs.readdirSync(r.dir)) if (file !== ".git") fs.rmSync(path.join(r.dir, file), { recursive: true });
  r.put("other.txt", "another history\n");
  r.commit("an unrelated root");
  r.sh("checkout", "-q", "-f", "-b", "lane", "dev/build");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the lane writes a right cite");
  r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--allow-unrelated-histories", "-m", "merge unrelated", "unrelated");
  r.put("src/a.js", code(10));
  r.sh("mv", "docs/a.md", "docs/b.md");
  r.commit("the code moves and the doc is renamed");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /DOC_LINE_DRIFT: this change moves the text that docs\/b\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/b\.md:1\./);
});

// diff-tree prints a bare header for a pair of equal trees (an empty commit, or a merge whose tree is a parent's), and
// the next pair's header follows it after a newline: the walk must not lose that next pair (real repo, 1530-commit
// push: a cite of docs/research/2026-11-13-callable-move-todos.md was judged at the wrong writer).
test("--all: a written cite whose commit follows an empty commit is still judged at its writer", (t) => {
  for (const rename of [false, true]) {
    const r = repo(t);
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", "see src/a.js:10\n");
    r.commit("the lane writes a right cite");
    r.sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "--allow-empty", "-m", "an empty commit");
    r.put("src/a.js", code(10));
    if (rename) r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("the code moves");
    const push = r.all();
    assert.equal(push.status, 1, `rename ${rename}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, new RegExp(`cites as src/a\\.js:10 to line 7 of src/a\\.js, at docs/${rename ? "b" : "a"}\\.md:1\\.`));
  }
});
