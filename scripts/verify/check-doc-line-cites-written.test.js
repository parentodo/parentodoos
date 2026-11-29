const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// DOC_LINE_DRIFT in --all for a number the push itself wrote: it is judged against the commit that wrote its doc line.
// Train 2 (2026-11-26): 8 stale cites in schedule-shift-rules.md passed, because the code moved inside merge 6e7928b3
// (and in a merge of a lane that wrote its cites on an older tree) while the doc lines stayed as written.
const SCRIPT = path.join(__dirname, "check-doc-line-cites.js");
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
const code = (n) => `${Array.from({ length: n }, (_, i) => `const line${i + 1} = ${i + 1};`).join("\n")}\n`;
const withHelper = (n) => `// helper 1\n// helper 2\n// helper 3\n${code(n)}`;

function repo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-written-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const sh = (...args) => { const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  put("scripts/verify/check-doc-line-cites.js", fs.readFileSync(SCRIPT));
  for (const lib of ["landing-base.js", "changed-paths.js", "gate-stamps.js"]) put(`scripts/verify/lib/${lib}`, fs.readFileSync(path.join(__dirname, "lib", lib)));
  put("scripts/verify/diff-risk.js", fs.readFileSync(path.join(__dirname, "diff-risk.js")));
  sh("init", "-q", "-b", "main");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  const all = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  put("src/a.js", withHelper(10));
  put("docs/a.md", "x\n");
  commit("base: the helper is above line1");
  sh("update-ref", "refs/heads/dev/build", "HEAD");
  return { dir, sh, put, commit, all };
}
const STALE = /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/a\.md:1\./;

test("--all: a cite the push wrote fails when a merge in the push moves its code, the doc line untouched (train 2, 6e7928b3)", (t) => {
  for (const inResolution of [false, true]) {
    const r = repo(t);
    r.sh("checkout", "-q", "-b", "other");
    r.put(inResolution ? "notes.txt" : "src/a.js", inResolution ? "other lane\n" : code(10));
    r.commit(inResolution ? "the other lane" : "the other lane removes the helper");
    r.sh("checkout", "-q", "-b", "lane", "dev/build");
    r.put("docs/a.md", "see src/a.js:10\n");
    r.commit("the lane cites line7 where it is on its tree (line 10)");
    r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "other");
    if (inResolution) r.put("src/a.js", code(10));
    r.commit(inResolution ? "merge; the resolution removes the helper" : "merge the other lane");
    assert.equal(r.sh("rev-list", "--parents", "-n", "1", "HEAD").split(" ").length, 3);
    const push = r.all();
    assert.equal(push.status, 1, `${inResolution}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, STALE);
  }
});

test("--all: a cite the push wrote fails when a later commit of the push moves its code (not only the tip)", (t) => {
  const r = repo(t);
  r.sh("checkout", "-q", "-b", "lane");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the cite is right here");
  r.put("src/a.js", code(10));
  r.commit("a later commit removes the helper (no pre-commit hook ran)");
  r.put("notes.txt", "unrelated\n");
  r.commit("an unrelated tip");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, STALE);
});

test("--all: a cite the push wrote passes while its code stays, after a fix in a later commit, and on disk before a commit", (t) => {
  const r = repo(t);
  r.sh("checkout", "-q", "-b", "lane");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the cite is right here");
  r.put("notes.txt", "unrelated\n");
  r.commit("an unrelated tip");
  const kept = r.all();
  assert.equal(kept.status, 0, kept.stdout + kept.stderr);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:7\n");
  r.commit("the code moves and the cite follows in one commit");
  const followed = r.all();
  assert.equal(followed.status, 0, followed.stdout + followed.stderr);
  r.put("docs/a.md", "see src/a.js:7\nand src/a.js:9\n");
  const onDisk = r.all();
  assert.equal(onDisk.status, 0, onDisk.stdout + onDisk.stderr);
});

// Review of 31f6ca38: git blame named the commit that last touched the doc line, not the one that wrote the number.
const staleAt = (line, cited = "src/a.js", file = "src/a.js") => new RegExp(`DOC_LINE_DRIFT: this change moves the text that docs/a\\.md cites as ${cited.replace(/[./]/g, "\\$&")}:10 to line 7 of ${file.replace(/[./]/g, "\\$&")}, at docs/a\\.md:${line}\\.`);
const filler = Array.from({ length: 20 }, (_, i) => `filler paragraph ${i + 1}`).join("\n");

test("--all: a written cite stays red after its doc line moves unedited, short and long lines (review finding 1)", (t) => {
  for (const [label, sentence] of [["short", "see src/a.js:10"], ["long", "the shift handler that this paragraph describes lives at src/a.js:10 in detail"]]) {
    const r = repo(t);
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", `${sentence}\n${filler}\n`);
    r.commit("the cite is right here");
    r.put("src/a.js", code(10));
    r.commit("the code moves");
    r.put("docs/a.md", `${filler}\n${sentence}\n`);
    r.commit("the doc line moves, unedited");
    const push = r.all();
    assert.equal(push.status, 1, `${label}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, staleAt(21), label);
  }
});

test("--all: a written suffix cite to a file a later commit renames is judged at its old path (review finding 2)", (t) => {
  for (const apart of [false, true]) {
    const r = repo(t);
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", "see a.js:10\n");
    r.commit("the cite is right here");
    r.sh("mv", "src/a.js", "lib.js");
    r.put("lib/a.js", fs.readFileSync(path.join(r.dir, "lib.js"), "utf8"));
    fs.rmSync(path.join(r.dir, "lib.js"));
    if (apart) r.commit("rename only");
    r.put("lib/a.js", code(10));
    r.commit(apart ? "then move the code" : "rename and move the code");
    r.put("notes.txt", "unrelated\n");
    r.commit("an unrelated tip");
    const push = r.all();
    assert.equal(push.status, 1, `${apart}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, staleAt(1, "a.js", "lib/a.js"));
  }
});

test("--all: a written cite in a shallow clone fails closed (review finding 3)", (t) => {
  const r = repo(t);
  for (const n of [1, 2]) { r.put("notes.txt", `history ${n}\n`); r.commit(`older history ${n}`); }
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the cite is right here");
  r.put("src/a.js", code(10));
  r.commit("the code moves");
  const clone = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-shallow-"));
  t.after(() => fs.rmSync(clone, { recursive: true, force: true }));
  const cloned = spawnSync("git", ["clone", "-q", "--depth", "3", "--no-single-branch", `file://${r.dir}`, clone], { encoding: "utf8", env });
  assert.equal(cloned.status, 0, cloned.stderr);
  const push = spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: clone, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /this clone is shallow, so the check cannot find the commit that wrote it/);
});

test("--all: a merge resolution that rewords a written cite line and keeps its number stays red (review finding 4)", (t) => {
  const r = repo(t);
  r.sh("checkout", "-q", "-b", "other");
  r.put("src/a.js", code(10));
  r.commit("the other lane removes the helper");
  r.sh("checkout", "-q", "-b", "lane", "dev/build");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the lane cites line7 where it is on its tree (line 10)");
  r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "other");
  r.put("docs/a.md", "in the merge: see src/a.js:10\n");
  r.commit("merge; the resolution rewords the line");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, staleAt(1));
});

// Train 3 B1 (review-train3.md): 13 cites right at 99c89a97 and wrong at 34e2cd3c passed, each only a terminal note:
// the cited text was gone (a function rewritten or grown, a line inserted inside) or now in several places.
function landed(t, source, doc) {
  const r = repo(t);
  r.put("src/b.js", source);
  r.put("docs/a.md", doc);
  r.commit("a right cite lands");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  return r;
}
const fn = (name, body) => [`function ${name}() {`, ...body, "}"];
const B = ["// head", ...fn("quota", ["  const a = 1;", "  return a;"]), ...fn("other", ["  return 2;"])].join("\n") + "\n";

test("--all: an old cite whose text left its line with no one new place fails (train 3 B1)", (t) => {
  for (const [label, after, cite, why] of [
    ["a range rewritten and moved", ["// head", "// new", ...fn("quota", ["  const a = 2;", "  return a;"]), ...fn("other", ["  return 2;"])], "src/b.js:2-5", /changed in this change; its first line is now line 3/],
    ["a line inserted inside, first line moved", ["// head", "// new", ...fn("quota", ["  const a = 1;", "  const b = 0;", "  return a;"]), ...fn("other", ["  return 2;"])], "src/b.js:2-5", /changed in this change; its first line is now line 3/],
    ["a line now in two places", ["// head", "// new", ...fn("quota", ["  const a = 1;", "  return a;"]), ...fn("other", ["  return 2;"]), "  return a;"], "src/b.js:4", /is now in 2 places \(lines 5, 10\)/],
    ["a line gone", ["// head", ...fn("quota", ["  const a = 1;"]), ...fn("other", ["  return 2;"])], "src/b.js:4", /is gone from src\/b\.js in this change/],
  ]) {
    const r = landed(t, B, `see ${cite}\n`);
    r.put("src/b.js", after.join("\n") + "\n");
    r.commit(label);
    const push = r.all();
    assert.equal(push.status, 1, `${label}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, why, label);
    assert.match(push.stdout, /No safe automatic fix: read the cite/, label);
  }
});

test("--all: an edit inside a cited range whose first line stays passes", (t) => {
  const r = landed(t, B, "see src/b.js:2-5\n");
  r.put("src/b.js", ["// head", ...fn("quota", ["  const a = 3;", "  const b = 4;", "  return a + b;"]), ...fn("other", ["  return 2;"])].join("\n") + "\n");
  r.commit("the function body changes, its start stays");
  const push = r.all();
  assert.equal(push.status, 0, push.stdout + push.stderr);
  const one = landed(t, B, "see src/b.js:3\n");
  one.put("src/b.js", B.replace("  const a = 1;", "  const a = 10;"));
  one.commit("the cited line is edited in place");
  const inPlace = one.all();
  assert.equal(inPlace.status, 0, inPlace.stdout + inPlace.stderr);
});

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

const runIn = (r, ...args) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", ...args], { cwd: r.dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });

// Every mode on one staged change: --staged, then the commit, then --all and --commit HEAD. Each must fail.
function failsInEveryMode(r, stale, label) {
  const staged = runIn(r, "--staged");
  assert.equal(staged.status, 1, `${label} staged: ${staged.stdout}${staged.stderr}`);
  assert.match(staged.stdout, stale, `${label} staged`);
  r.commit(label);
  for (const args of [["--all"], ["--commit", "HEAD"]]) {
    const out = runIn(r, ...args);
    assert.equal(out.status, 1, `${label} ${args[0]}: ${out.stdout}${out.stderr}`);
    assert.match(out.stdout, stale, `${label} ${args[0]}`);
  }
}

function landedCite(t) {
  const r = repo(t);
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("a right cite lands");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  return r;
}
const renamedStale = /DOC_LINE_DRIFT: this change moves the text that docs\/b\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/b\.md:1\./;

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

// Review r3 of e853d6ba: three silent greens in docs that move onto a path the base still holds, each green at base
// 07fa0805 too.
const check = (r, ...args) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", ...args], { cwd: r.dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
const proseLines = Array.from({ length: 10 }, (_, i) => `prose ${i}`);
const citing = (n, rewritten = false) => `see src/a.js:${n}\n${proseLines.map((line, i) => (rewritten && i < 6 ? `${line} rewritten` : line)).join("\n")}\n`;
const otherDoc = (cite = "") => `${cite}${Array.from({ length: 10 }, (_, i) => `another doc about the invite flow, line ${i}`).join("\n")}\n`;
const staleIn = (doc) => new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:10.*at ${doc.replace(/[./]/g, "\\$&")}:1\\.`);

// The walk reaches the doc's old path although the base holds another doc at its new path (r3 finding 1, n10).
test("--all: a doc moved onto a path an earlier commit of the push deleted is read at its old path", (t) => {
  for (const { label, steps, cite = 10, red = true } of [
    { label: "git rm b, then git mv a b with the code move (n10)", steps: ["rm", "move mv"] },
    { label: "code move, git rm b, git mv a b (N10b)", steps: ["move", "rm", "mv"] },
    { label: "git rm b, git mv a b with the code move, then a rewrite", steps: ["rm", "move mv", "rewrite"] },
    { label: "control without the git mv (n10c)", steps: ["rm", "move"] },
    { label: "good twin, the cite follows (n10g)", steps: ["rm", "move mv"], cite: 7, red: false },
    { label: "good twin with a rewrite", steps: ["rm", "move mv", "rewrite"], cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/b.md", otherDoc());
    r.commit("a right cite lands beside an unrelated doc b");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    let doc = "docs/a.md";
    for (const step of steps) {
      if (step === "rm") r.sh("rm", "-q", "docs/b.md");
      if (step.includes("move")) r.put("src/a.js", code(10));
      if (step.includes("mv")) { r.sh("mv", "docs/a.md", "docs/b.md"); doc = "docs/b.md"; }
      if (step.includes("mv") || step.includes("move")) r.put(doc, citing(cite));
      if (step === "rewrite") r.put(doc, citing(cite, true));
      r.commit(step);
    }
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn(doc), label);
  }
});

// git mv -f (or a copy over the doc and a delete) leaves the new path a modify, so plain -M -C pair nothing
// (r3 finding 2, n1).
test("--all, --staged and --commit: a doc moved with git mv -f over another doc is read at its old path", (t) => {
  for (const { label, over = "", apart = false, cite = 10, red = true, mv = true } of [
    { label: "git mv -f with the code move (n1)" },
    { label: "git mv -f over a doc with its own cite", over: "see src/a.js:3\n" },
    { label: "the code move, then git mv -f", apart: true },
    { label: "control: git rm b, a stays (n1c)", mv: false },
    { label: "good twin, the cite follows (n1g)", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/b.md", otherDoc(over));
    r.commit("a right cite lands beside doc b");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    if (apart) r.commit("the code moves");
    if (mv) r.sh("mv", "-f", "docs/a.md", "docs/b.md");
    else r.sh("rm", "-q", "docs/b.md");
    const doc = mv ? "docs/b.md" : "docs/a.md";
    if (cite !== 10) r.put(doc, citing(cite));
    r.sh("add", "-A");
    const modes = apart ? [["--all"]] : [["--staged"], ["--all"], ["--commit", "HEAD"]];
    for (const mode of modes) {
      if (mode[0] === "--all") r.commit("git mv -f over b");
      const out = check(r, ...mode);
      assert.equal(out.status, red ? 1 : 0, `${label} ${mode[0]}: ${out.stdout}${out.stderr}`);
      if (red) assert.match(out.stdout, staleIn(doc), `${label} ${mode[0]}`);
    }
  }
});

// Two branches bring docs/b.md from different paths (the lane's git mv a b, a side branch's git mv c b): every path
// the walk reaches is judged, whichever merge parent comes first (r3 finding 3, W1 and W2).
test("--all: a doc that two merged branches bring from two paths is judged at each", (t) => {
  // c holds a's prose without the cite, so the merge's b is a modify of the side branch's b, not a rewrite (W3).
  const near = `${proseLines.join("\n")}\n`;
  for (const { label, merge, cite = 10, red = true, side = otherDoc() } of [
    { label: "the lane merges the side branch (W1)", merge: "lane" },
    { label: "the side branch merges the lane (W2)", merge: "side" },
    { label: "W3, the lane merges the side branch", merge: "lane", side: near },
    { label: "W3, the side branch merges the lane", merge: "side", side: near },
    { label: "control without the side branch", merge: null },
    { label: "good twin W1, the cite follows", merge: "lane", cite: 7, red: false },
    { label: "good twin W2, the cite follows", merge: "side", cite: 7, red: false },
    { label: "good twin W3, the lane merges", merge: "lane", side: near, cite: 7, red: false },
    { label: "good twin W3, the side branch merges", merge: "side", side: near, cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/c.md", side);
    r.commit("a right cite lands beside an unrelated doc c");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "side");
    r.sh("mv", "docs/c.md", "docs/b.md");
    r.commit("the side branch renames c to b");
    r.sh("checkout", "-q", "-b", "lane", "dev/build");
    r.put("src/a.js", code(10));
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("the lane renames a to b with the code move");
    if (merge) {
      if (merge === "side") r.sh("checkout", "-q", "side");
      spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", merge === "lane" ? "side" : "lane"], { cwd: r.dir, env });
      for (const stray of fs.readdirSync(path.join(r.dir, "docs"))) if (stray !== "b.md") fs.rmSync(path.join(r.dir, "docs", stray));
      r.put("docs/b.md", citing(10));
      r.commit("merge; b.md keeps the lane's text");
      assert.equal(r.sh("rev-list", "--parents", "-n", "1", "HEAD").split(" ").length, 3, label);
    }
    r.put("docs/b.md", citing(cite, true));
    r.commit("a rewrite of six prose lines");
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/b.md"), label);
  }
});

// Attack on 040449e9 (round 4): -B paired a doc that absorbs a longer doc with that doc and dropped its own base text,
// so its old stale cite passed (a regression: red at 07fa0805 and e853d6ba).
const bigDoc = (tag = "invite flow") => Array.from({ length: 30 }, (_, i) => `another doc about the ${tag}, line ${i}\n`).join("");
test("--all, --staged and --commit: a doc that takes in a longer doc is still read at its own path", (t) => {
  for (const { label, kind, cite = 10, red = true } of [
    { label: "b appended to a and deleted, with the code move (F1)", kind: "append" },
    { label: "a takes b's text, keeps its cite line, b deleted (F1b)", kind: "replace" },
    { label: "a takes the text of c, which is rewritten (F1x)", kind: "copy" },
    { label: "the code move, then the consolidation (F1s)", kind: "apart" },
    { label: "a cite the push wrote, the code move, then the consolidation (F1w)", kind: "written" },
    { label: "control: b kept (F1c)", kind: "keep" },
    { label: "good twin F1", kind: "append", cite: 7, red: false },
    { label: "good twin F1x", kind: "copy", cite: 7, red: false },
    { label: "good twin F1s", kind: "apart", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", kind === "written" ? `x\n${proseLines.join("\n")}\n` : citing(10));
    r.put(kind === "copy" ? "docs/c.md" : "docs/b.md", bigDoc());
    r.commit("a doc beside a longer doc");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (kind === "written") { r.put("docs/a.md", citing(10)); r.commit("the push writes a right cite"); }
    r.put("src/a.js", code(10));
    if (kind === "apart" || kind === "written") r.commit("the code moves");
    if (kind === "replace") r.put("docs/a.md", `see src/a.js:${cite}\n${bigDoc()}`);
    else r.put("docs/a.md", `${citing(cite)}${bigDoc()}`);
    if (kind === "copy") r.put("docs/c.md", bigDoc("billing"));
    else if (kind !== "keep") r.sh("rm", "-q", "docs/b.md");
    r.sh("add", "-A");
    const modes = ["apart", "written"].includes(kind) ? [["--all"]] : [["--staged"], ["--all"], ["--commit", "HEAD"]];
    for (const mode of modes) {
      if (mode[0] === "--all") r.commit("the consolidation");
      const out = check(r, ...mode);
      assert.equal(out.status, red ? 1 : 0, `${label} ${mode[0]}: ${out.stdout}${out.stderr}`);
      if (red) assert.match(out.stdout, staleIn("docs/a.md"), `${label} ${mode[0]}`);
    }
  }
});

// The walk's landing-side reading at an older landing parent counts even when its path is the base's own path
// (attack on 040449e9, D1: green at 07fa0805 and e853d6ba too).
test("--all: a doc is read at the older landing parent it came from, also at its own path", (t) => {
  for (const { label, cite, red } of [
    { label: "dev/build drops the cite line, the lane's merge keeps it (D1)", cite: 10, red: true },
    { label: "good twin, the cite follows", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.commit("the lane moves the code");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("docs/a.md", `${proseLines.join("\n")}\n`);
    r.commit("dev/build drops the cite line");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build");
    r.put("docs/a.md", citing(cite));
    r.commit("merge dev/build; the resolution keeps the cite line");
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/a.md"), label);
  }
});

// A reading at an older landing parent (the lane's fork point) must not judge a number that dev/build renumbered: the
// landing base's own doc has that number and the reading at the landing base judges it (attack on d34202c9, N1n: a
// right number red at d34202c9 only).
test("--all: a number dev/build renumbered after the lane forked passes, and a stale one the lane puts back fails", (t) => {
  const doc = (first, last, note = "") => `see src/a.js:${first}\n${proseLines.join("\n")}\nand src/a.js:${last}\n${note}`;
  for (const { label, before, first, red } of [
    { label: "the lane edits the doc before it merges dev/build (N1n)", before: true, first: 13, red: false },
    { label: "the lane edits the doc after it merges dev/build", before: false, first: 13, red: false },
    { label: "the merge keeps the old number", before: true, first: 10, red: true },
    { label: "the lane puts the old number back after the merge", before: false, first: 10, red: true },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", doc(10, 13));
    r.commit("two right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (before) r.put("docs/a.md", doc(10, 13, "lane note\n"));
    else r.put("notes.txt", "lane\n");
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", doc(13, 16));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    if (before) r.put("docs/a.md", doc(first, 16, "lane note\n"));
    r.commit("merge dev/build");
    if (!before) { r.put("docs/a.md", doc(first, 16, "lane note\n")); r.commit("the lane edits the doc"); }
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/a.md"), label);
  }
});

// git mv -f with the code move, then a rewrite: no diff from the landing base pairs the doc, and only the walk's -B
// diff reaches its old path (attack on 040449e9, C1r; green at e853d6ba and 07fa0805).
test("--all: a doc moved with git mv -f and rewritten in a later commit is read at its old path", (t) => {
  for (const { label, cite, red } of [
    { label: "git mv -f with the code move, then a rewrite (C1r)", cite: 10, red: true },
    { label: "good twin, the cite follows", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/b.md", otherDoc());
    r.commit("a right cite lands beside doc b");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.sh("mv", "-f", "docs/a.md", "docs/b.md");
    r.commit("git mv -f over b with the code move");
    r.put("docs/b.md", citing(cite, true));
    r.commit("a rewrite of six prose lines");
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/b.md"), label);
  }
});

// The fork-point reading leaves a number to the landing base only on a doc line the landing base's doc has as it is:
// a stale line that keeps a number dev/build gave another line passes otherwise, since the landing base reading
// skips a cited file the push left as dev/build has it (attack on 21061c7e, V1; green at 07fa0805 and e853d6ba too).
test("--all: a stale number equal to one dev/build renumbered on another line fails", (t) => {
  const doc = (first, last, lastWords = "and") => `see src/a.js:${first}\n${proseLines.join("\n")}\n${lastWords} src/a.js:${last}\n`;
  for (const { label, before, last, red } of [
    { label: "the lane rewords the last line, the merge keeps it stale (V1 pre)", before: true, last: 13, red: true },
    { label: "the lane puts the old number on the last line after the merge (V1 post)", before: false, last: 13, red: true },
    { label: "good twin pre, the reworded line follows", before: true, last: 16, red: false },
    { label: "good twin post", before: false, last: 16, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", doc(10, 13));
    r.commit("two right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (before) r.put("docs/a.md", doc(10, 13, "and, reworded,"));
    else r.put("notes.txt", "lane\n");
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", doc(13, 16));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    if (before) r.put("docs/a.md", doc(13, last, "and, reworded,"));
    r.commit("merge dev/build");
    if (!before) { r.put("docs/a.md", doc(13, last, "and, put back,")); r.commit("the lane edits the last line"); }
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:13.*at docs/a\\.md:12\\.`), label);
  }
});

// The vouch and the old-cite rule match a doc line by its position through the diff, not by its text anywhere in the
// doc: a stale line with the same text as a line of dev/build's doc is the lane's line (review r4 of 83eb9405,
// finding 1: A9d, A9c and dup.sh, green at 07fa0805 and e853d6ba too).
test("--all: a stale number on a line whose text a dev/build doc line also has fails", (t) => {
  const P = proseLines;
  const see = (n, words = "see") => `${words} src/a.js:${n}`;
  for (const { label, fork, lane, dev, merged, post = null, stale = 0 } of [
    { label: "A9d: the lane writes a line, dev/build renumbers its own line to the same text", fork: [...P, see(10)], lane: [...P, see(10), see(13)], dev: [...P, see(13)], merged: [...P, see(13), see(13)], stale: 12 },
    { label: "A9d control, other text", fork: [...P, see(10)], lane: [...P, see(10), see(13, "look")], dev: [...P, see(13)], merged: [...P, see(13), see(13, "look")], stale: 12 },
    { label: "A9d good twin", fork: [...P, see(10)], lane: [...P, see(10), see(13)], dev: [...P, see(13)], merged: [...P, see(13), see(16)] },
    { label: "A9c: the lane drops line 1 and keeps line 2 stale, equal to dev/build's line 1", fork: [...P, "src/a.js:10", "src/a.js:13"], lane: [...P, "src/a.js:13", "lane prose"], dev: [...P, "src/a.js:13", "src/a.js:16"], merged: [...P, "src/a.js:13", "lane prose"], stale: 11 },
    { label: "A9c control, other text", fork: [...P, "src/a.js:10", see(13, "and")], lane: [...P, see(13, "and"), "lane prose"], dev: [...P, "src/a.js:13", see(16, "and")], merged: [...P, see(13, "and"), "lane prose"], stale: 11 },
    { label: "A9c good twin", fork: [...P, "src/a.js:10", "src/a.js:13"], lane: [...P, "src/a.js:13", "lane prose"], dev: [...P, "src/a.js:13", "src/a.js:16"], merged: [...P, "src/a.js:16", "lane prose"] },
    { label: "dup pre: the reworded last line has the text of dev/build's first line", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P, see(13)], dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(13)], stale: 12 },
    { label: "dup control, other text", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P, see(13, "look")], dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(13, "look")], stale: 12 },
    { label: "dup good twin", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P, see(13)], dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(16)] },
    { label: "dup post: the line is put back after the merge", fork: [see(10), ...P, see(13, "and")], lane: null, dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(16, "and")], post: [see(13), ...P, see(13)], stale: 12 },
  ]) {
    const text = (rows) => `${rows.join("\n")}\n`;
    const r = repo(t);
    r.put("docs/a.md", text(fork));
    r.commit("right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (lane) r.put("docs/a.md", text(lane));
    else r.put("notes.txt", "lane\n");
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", text(dev));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    r.put("docs/a.md", text(merged));
    r.commit("merge dev/build");
    if (post) { r.put("docs/a.md", text(post)); r.commit("the lane edits the doc"); }
    const push = r.all();
    assert.equal(push.status, stale ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (stale) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:13.*at docs/a\\.md:${stale}\\.`), label);
  }
});

// The vouch takes a doc line only when the diff keeps it as it is, from dev/build's doc and from the older doc: an edited
// line at the same place is not dev/build's line (review r5 of f7198890, finding 1: a reword that keeps a number equal
// to dev/build's renumber, red at 83eb9405), and dev/build moving its own cite lines is not the lane's line (finding 2,
// right numbers red at f7198890 only).
test("--all: a doc line counts as dev/build's only when the diff keeps it as it is", (t) => {
  const P = proseLines;
  const P5 = P.map((line, i) => (i === 5 ? `${line} edited by the lane` : line));
  const see = (n, words = "see") => `${words} src/a.js:${n}`;
  for (const { label, fork, lane, dev, merged, stale = 0 } of [
    { label: "R5 control: the lane re-points its line with other text, dev/build renumbers to the same number", fork: [...P, "src/a.js:10", see(13, "and")], lane: [...P, see(13, "now"), see(13, "and")], dev: [...P, "src/a.js:13", see(16, "and")], merged: [...P, see(13, "now"), see(16, "and")], stale: 11 },
    { label: "R5 control good twin", fork: [...P, "src/a.js:10", see(13, "and")], lane: [...P, see(13, "now"), see(13, "and")], dev: [...P, "src/a.js:13", see(16, "and")], merged: [...P, see(16, "now"), see(16, "and")] },
    { label: "R1 top: the lane rewords the line and its number", fork: [see(10), ...P], lane: [see(13, "use"), ...P], dev: [see(13), ...P], merged: [see(13, "use"), ...P], stale: 1 },
    { label: "R1 top good twin", fork: [see(10), ...P], lane: [see(13, "use"), ...P], dev: [see(13), ...P], merged: [see(16, "use"), ...P] },
    { label: "R1 end", fork: [...P, see(10)], lane: [...P, see(13, "use")], dev: [...P, see(13)], merged: [...P, see(13, "use")], stale: 11 },
    { label: "R1 end good twin", fork: [...P, see(10)], lane: [...P, see(13, "use")], dev: [...P, see(13)], merged: [...P, see(16, "use")] },
    { label: "M3: dev/build swaps its two cite lines and renumbers, the lane edits prose", fork: [see(10), see(13, "and"), ...P], lane: [see(10), see(13, "and"), ...P5], dev: [see(16, "and"), see(13), ...P], merged: [see(16, "and"), see(13), ...P5] },
    { label: "M1: dev/build moves line 1 down and renumbers both, the lane edits prose", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P5, see(13, "and")], dev: [...P, see(13), see(16, "and")], merged: [...P5, see(13), see(16, "and")] },
    { label: "M1 stale: the merge keeps the old number on the and line", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P5, see(13, "and")], dev: [...P, see(13), see(16, "and")], merged: [...P5, see(13), see(13, "and")], stale: 12 },
    { label: "M2: dev/build deletes one cite line and moves and renumbers the other", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P5, see(13, "and")], dev: [...P, see(13)], merged: [...P5, see(13)] },
    { label: "b5 twin, red when right (named): the merge moves dev/build's renumbered line where the diff does not keep it", fork: [see(10), ...P], lane: [see(10), ...P, see(13)], dev: [see(13), ...P], merged: [...P, see(13), see(16)], stale: 11 },
  ]) {
    const text = (rows) => `${rows.join("\n")}\n`;
    const r = repo(t);
    r.put("docs/a.md", text(fork));
    r.commit("right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", text(lane));
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", text(dev));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    r.put("docs/a.md", text(merged));
    r.commit("merge dev/build");
    const push = r.all();
    assert.equal(push.status, stale ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (stale) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:13.*at docs/a\\.md:${stale}\\.`), label);
  }
});
