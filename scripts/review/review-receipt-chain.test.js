const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const {
  REVIEWER, AUTHOR, git, run, commit, commitFiles, forgeSelf, mergeThroughHook, checkRange, outputOf, integrationRepo, sh,
  laneReport, receiptDir, hooksPath, jsTests, gitEnv,
} = require("./review-receipt.fixture.js");

const ok = (r) => assert.equal(r.status, 0, outputOf(r));

// Each link gets its own review report, the way separate reviews of stacked lanes do. Reports live under .git so the
// worktree stays clean for record.
function reportFor(repo, head) {
  const file = path.join(repo, ".git", `review-${head.slice(0, 12)}.md`);
  fs.writeFileSync(file, `# review\n\n- recommendation: APPROVE\n\nReviewed head: ${head} Reviewer: ${REVIEWER}\n\n✔ 4 tests passed\n`);
  return file;
}

function link(repo, range, { self = false, verdict = "APPROVE", report } = {}) {
  const head = git(repo, "rev-parse", range.slice(range.lastIndexOf("..") + 2));
  const who = self ? ["--self", "--reviewer", "lane-1"] : ["--reviewer", REVIEWER, "--author", AUTHOR, "--evidence", laneReport(repo, head)];
  return run(repo, ["record", "--range", range, ...who, "--verdict", verdict, "--report", report || reportFor(repo, head), "--allow-non-head"]);
}

// dev/build D0 -> lane: a (code, independent D0..a), b (code, independent a..b), c (docs, self b..c); dev/build moves.
function stack(t, { train = false } = {}) {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..${b}`));
  const c = commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${b}..${c}`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "dev/build moved");
  if (train) {
    git(repo, "checkout", "-q", "-b", "integ/k");
    commit(repo, "train work");
  }
  return { repo, d0, a, b, c };
}

function landsEverywhere(repo, branch) {
  const before = git(repo, "rev-parse", "HEAD");
  const hook = mergeThroughHook(repo, branch);
  ok(hook);
  ok(checkRange(repo, `${before}..HEAD`));
  return hook;
}

function refusedEverywhere(repo, branch, reason) {
  const before = git(repo, "rev-parse", "HEAD");
  const hook = mergeThroughHook(repo, branch);
  assert.notEqual(hook.status, 0, "merge hook must refuse");
  assert.match(outputOf(hook), reason);
  sh(repo, "merge", "--abort");
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-ff", "-m", `merge ${branch}`, branch));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0, "range check must refuse");
  assert.match(outputOf(range), reason);
}

test("C1 chain independent + independent + self lands on dev/build, hook and range", (t) => {
  const { repo } = stack(t);
  const hook = landsEverywhere(repo, "lane");
  assert.match(outputOf(hook), /receipt chain of 3 links/);
});

test("C2 the same chain lands on a train branch", (t) => {
  const { repo } = stack(t, { train: true });
  ok(mergeThroughHook(repo, "lane"));
});

test("C3 fork at a: the chain to c skips a's other child s, and s lands later through its own receipt", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  git(repo, "checkout", "-q", "-b", "side");
  const s = commitFiles(repo, "S test", { "functions/test/s.test.js": 'test("s", () => {});\n' });
  ok(link(repo, `${a}..${s}`, { self: true }));
  git(repo, "checkout", "-q", "lane");
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..${b}`));
  const c = commitFiles(repo, "C code", { "functions/src/c.js": "1\n" });
  ok(link(repo, `${b}..${c}`));
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "dev/build moved");
  const before = git(repo, "rev-parse", "HEAD");
  ok(mergeThroughHook(repo, "lane"));
  ok(mergeThroughHook(repo, "side"));
  ok(checkRange(repo, `${before}..HEAD`));
});

test("C4 four independent links on a train whose first parent lacks the lane's base; a gap there refuses", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "integ/k");
  commit(repo, "train work");
  git(repo, "checkout", "-q", "dev/build");
  const e = commitFiles(repo, "E code landed on dev/build by another train", { "functions/src/e.js": "1\n" });
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${e}..${a}`));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..${b}`));
  const c = commitFiles(repo, "C code", { "functions/src/c.js": "1\n" });
  ok(link(repo, `${b}..${c}`));
  git(repo, "checkout", "-q", "integ/k");
  const gap = mergeThroughHook(repo, "lane");
  assert.notEqual(gap.status, 0, "no receipt ends at e yet");
  assert.match(outputOf(gap), new RegExp(`no receipt ends at ${e.slice(0, 12)}, so the chain has a gap`));
  sh(repo, "merge", "--abort");
  ok(link(repo, `${d0}..${e}`));
  const hook = mergeThroughHook(repo, "lane");
  ok(hook);
  assert.match(outputOf(hook), /receipt chain of 4 links/);
});

test("C5 verify-report in the merge hook checks the report of every link of a chain that ends in a self link", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B test", { "functions/test/b.test.js": 'test("b", () => {});\n' });
  ok(link(repo, `${a}..${b}`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "dev/build moved");
  const hook = landsEverywhere(repo, "lane");
  for (const head of [a, b]) assert.match(outputOf(hook), new RegExp(`review report \\S+ covers ${head}`));
});

test("N1 gap: no receipt ends at a2", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a2}..${b}`));
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", new RegExp(`no receipt ends at ${a2.slice(0, 12)}, so the chain has a gap`));
});

test("N2 a forged self link hides a code file", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B code under a self link", { "functions/src/b.js": "1\n", "docs/b.md": "# b\n" });
  forgeSelf(repo, a, b);
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", /chain: independent receipt is required: \S+ changes files that are not docs or tests:\n\s*functions\/src\/b\.js/);
});

test("N3 a head strictly inside a self last link does not land, though that link's own range is docs", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const mid = commitFiles(repo, "code", { "functions/src/x.js": "1\n" });
  const c = commitFiles(repo, "docs + revert", { "functions/src/x.js": null, "docs/b.md": "# b\n" });
  ok(link(repo, `${a}..${c}`, { self: true }));
  git(repo, "branch", "-q", "mid", mid);
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "mid", new RegExp(`no receipt ends at ${mid.slice(0, 12)}, so the chain has a gap`));
});

test("N4 an independent REQUEST_CHANGES at an intermediate head beats the self receipt there", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { self: true }));
  ok(link(repo, `${d0}..${a}`, { verdict: "REQUEST_CHANGES" }));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..${b}`));
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", new RegExp(`${a}\\.json is not APPROVE`));
});

test("N5 a link whose base is not below its head (forged, off the merged line)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fork");
  const x = commitFiles(repo, "X docs", { "docs/x.md": "# x\n" });
  ok(link(repo, `${d0}..${x}`, { self: true }));
  git(repo, "checkout", "-q", "-b", "lane", d0);
  const b = commitFiles(repo, "B docs", { "docs/b.md": "# b\n", "functions/src/u.js": "1\n" });
  forgeSelf(repo, x, b);
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", /(is not on the reviewed line|has none that apply\)) \(chain: link \S+: its base is not below its head\)\n/);
});

test("N6 two links share one review report", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  const shared = reportFor(repo, a);
  fs.appendFileSync(shared, `Reviewed head: ${b}\n`);
  ok(link(repo, `${d0}..${a}`, { report: shared }));
  ok(link(repo, `${a}..${b}`, { report: shared }));
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", /two links share one review report/);
});

test("N6b two links whose reports are copies of one file", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  const one = reportFor(repo, a);
  fs.appendFileSync(one, `Reviewed head: ${b}\n`);
  const two = path.join(repo, ".git", "copy.md");
  fs.copyFileSync(one, two);
  ok(link(repo, `${d0}..${a}`, { report: one }));
  ok(link(repo, `${a}..${b}`, { report: two }));
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", /two links share one review report/);
});

test("N7 stale head: the lane was amended after its middle link was recorded", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..${b}`));
  git(repo, "reset", "-q", "--hard", a);
  const b2 = commitFiles(repo, "B code v2", { "functions/src/b.js": "2\n" });
  const c = commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${b2}..${c}`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", new RegExp(`no receipt ends at ${b2.slice(0, 12)}, so the chain has a gap`));
});

test("N8 a self link that merges an unreviewed code branch into the stack", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "side");
  commitFiles(repo, "X code, never reviewed", { "functions/src/x.js": "1\n" });
  git(repo, "checkout", "-q", "-b", "lane", d0);
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "take side", "side");
  const c = commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  forgeSelf(repo, a, c);
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", /chain: independent receipt is required: \S+ changes files that are not docs or tests:\n\s*functions\/src\/x\.js/);
});

test("N9 the merge takes the lane's stale copy of a code file dev/build changed", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "old\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const c = commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a}..${c}`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "dev/build fixes z", { "functions/src/z.js": "new\n" });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  ok(sh(repo, "merge", "--no-commit", "--no-ff", "lane"));
  git(repo, "checkout", "lane", "--", "functions/src/z.js");
  const hook = sh(repo, "commit", "-m", "merge lane");
  assert.notEqual(hook.status, 0, outputOf(hook));
  const reason = /the merge lands paths no chain link changed \(a stale copy from the lane\):\n\s*functions\/src\/z\.js/;
  assert.match(outputOf(hook), reason);
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0);
  assert.match(outputOf(range), reason);
});

test("N10 a chain longer than the cap", (t) => {
  const repo = integrationRepo(t, "dev/build");
  let base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  for (let i = 0; i < 9; i += 1) {
    const head = commitFiles(repo, `link ${i}`, { [`functions/src/l${i}.js`]: "1\n" });
    ok(link(repo, `${base}..${head}`));
    base = head;
  }
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", /chain is longer than 8 links/);
});

test("N11 the merge hook reads every link's report: a missing middle report refuses", (t) => {
  const { repo, b } = stack(t);
  fs.rmSync(path.join(repo, ".git", `review-${b.slice(0, 12)}.md`));
  const hook = mergeThroughHook(repo, "lane");
  assert.notEqual(hook.status, 0, "merge hook must refuse");
  assert.match(outputOf(hook), /review-[0-9a-f]{12}\.md but that file does not exist/);
});

// D0..a and a..b are independent and the last link ends at the merged head, so a receipt names it. The hook must still
// read the reports of every link, not only the one that names the head.
for (const [name, gone, reason] of [
  ["review report", (repo, a) => path.join(repo, ".git", `review-${a.slice(0, 12)}.md`), /review-[0-9a-f]{12}\.md but that file does not exist/],
  ["lane report", (repo, a) => path.join(repo, `lane-${a.slice(0, 12)}.md`), /lane report .*lane-[0-9a-f]{12}\.md but that file does not exist/],
]) {
  test(`N13 a missing middle ${name} refuses when the last link names the merged head`, (t) => {
    const repo = integrationRepo(t, "dev/build");
    const d0 = git(repo, "rev-parse", "HEAD");
    git(repo, "checkout", "-q", "-b", "lane");
    const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
    ok(link(repo, `${d0}..${a}`));
    const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
    ok(link(repo, `${a}..${b}`));
    git(repo, "checkout", "-q", "dev/build");
    commit(repo, "dev/build moved");
    fs.rmSync(gone(repo, a));
    const hook = mergeThroughHook(repo, "lane");
    assert.notEqual(hook.status, 0, "merge hook must refuse");
    assert.match(outputOf(hook), reason);
  });
}

test("N14 an independent REQUEST_CHANGES at the landed head refuses although a self link runs past it", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B docs", { "docs/b.md": "# b\n" });
  ok(link(repo, `${d0}..${b}`, { verdict: "REQUEST_CHANGES" }));
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a}..HEAD`, { self: true }));
  git(repo, "branch", "-q", "mid", b);
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "dev/build moved");
  refusedEverywhere(repo, "mid", new RegExp(`(verdict is REQUEST_CHANGES for|an independent receipt rejects) ${b.slice(0, 12)}`));
});

// Finding 1 of review r1: the landed head is strictly inside an independent last link. x adds code that h removes, so
// the reviewed diff a..h never shows it. Only a receipt that ends exactly at the landed head can end a chain.
test("N15 a head strictly inside an independent last link does not land", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const x = commitFiles(repo, "X evil", { "functions/src/evil.js": "1\n" });
  commitFiles(repo, "H code, evil gone", { "functions/src/evil.js": null, "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..HEAD`));
  git(repo, "branch", "-q", "mid", x);
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "dev/build moved");
  refusedEverywhere(repo, "mid", new RegExp(`no receipt ends at ${x.slice(0, 12)}`));
});

// Finding 2: in a mixed chain a landed path that no unlanded independent link changed must be self eligible on what the
// merge lands. Here the lower lane's commit a (z v1) already landed, dev/build fixed z, and the merge takes the stale z.
test("N16 a mixed chain does not land a revert of a dev/build fix through a self link", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "v0\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/z.js": "v1\n" });
  const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a2}`));
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a2}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-ff", "-m", "merge a", a));
  commitFiles(repo, "dev/build fixes z", { "functions/src/z.js": "v2\n" });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  ok(sh(repo, "merge", "--no-commit", "--no-ff", "lane"));
  git(repo, "checkout", "lane", "--", "functions/src/z.js");
  const hook = sh(repo, "commit", "-m", "merge lane");
  assert.notEqual(hook.status, 0, outputOf(hook));
  const reason = /not docs or tests:\n\s*functions\/src\/z\.js/;
  assert.match(outputOf(hook), reason);
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0);
  assert.match(outputOf(range), reason);
});

test("N16b a mixed chain does not land the removal of a dev/build test through a self link", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "t", { "functions/test/t.test.js": jsTests("base") });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${d0}..${b}`));
  commitFiles(repo, "C test", { "functions/test/t.test.js": jsTests("base", "lane") });
  ok(link(repo, `${b}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "dev/build test", { "functions/test/t.test.js": jsTests("base", "devfix regression") });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  sh(repo, "merge", "--no-commit", "--no-ff", "lane");
  git(repo, "checkout", "lane", "--", "functions/test/t.test.js");
  const hook = sh(repo, "commit", "-m", "merge lane");
  assert.notEqual(hook.status, 0, outputOf(hook));
  assert.match(outputOf(hook), /removes or renames tests/);
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0);
  assert.match(outputOf(range), /removes or renames tests/);
});

// Finding 3: a chain in the plain path is judged on what lands, base..rev, as a single self receipt is. X merges the
// lane into a train and takes the lane's stale z, so the self link a..X shows only docs.
test("N17 a train merge does not land a stale code pick through a self chain", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "old\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { self: true }));
  git(repo, "checkout", "-q", "-b", "integ/k", d0);
  const t1 = commitFiles(repo, "T1 fixes z", { "functions/src/z.js": "new\n" });
  ok(link(repo, `${d0}..${t1}`));
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-commit", "--no-ff", "lane"));
  git(repo, "checkout", "lane", "--", "functions/src/z.js");
  fs.writeFileSync(path.join(repo, "docs", "m.md"), "# m\n");
  git(repo, "add", "-A");
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  ok(link(repo, `${a}..HEAD`, { self: true }));
  const range = checkRange(repo, `${d0}..HEAD`);
  assert.notEqual(range.status, 0, outputOf(range));
  assert.match(outputOf(range), /functions\/src\/z\.js/);
});

test("N17b an octopus merge does not land a stale code pick through a self chain", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "old\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { self: true }));
  git(repo, "checkout", "-q", "-b", "side", d0);
  commitFiles(repo, "S docs", { "docs/s.md": "# s\n" });
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "dev/build fixes z", { "functions/src/z.js": "new\n" });
  const before = git(repo, "rev-parse", "HEAD");
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-commit", "--no-ff", "lane", "side"));
  git(repo, "checkout", "lane", "--", "functions/src/z.js");
  ok(sh(repo, "commit", "--no-verify", "-m", "octopus"));
  ok(link(repo, `${a}..HEAD`, { self: true }));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0, outputOf(range));
  assert.match(outputOf(range), /functions\/src\/z\.js/);
});

// Merge lane into dev/build through the hook after pick rewrites the index, then commit it without the hook and run
// range mode on it: both must refuse for reason.
function pickRefusedEverywhere(repo, branch, pick, reason) {
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  sh(repo, "merge", "--no-commit", "--no-ff", branch);
  pick(repo);
  const hook = sh(repo, "commit", "-m", `merge ${branch}`);
  assert.notEqual(hook.status, 0, outputOf(hook));
  assert.match(outputOf(hook), reason);
  ok(sh(repo, "commit", "--no-verify", "-m", `merge ${branch}`));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0, outputOf(range));
  assert.match(outputOf(range), reason);
}

const nohook = (repo, ...args) => ok(sh(repo, "-c", "core.hooksPath=/dev/null", ...args));
const bashIn = (repo, script) => ok(spawnSync("bash", ["-c", script], { cwd: repo, encoding: "utf8", env: gitEnv() }));
// functions/src/<prefix><byte>.js, a name that is not UTF-8.
function rawWrite(repo, prefix, byte, content) {
  fs.mkdirSync(path.join(repo, path.dirname(`${prefix}x`)), { recursive: true });
  fs.writeFileSync(Buffer.concat([Buffer.from(path.join(repo, prefix)), Buffer.from([byte]), Buffer.from(".js")]), content);
}
const octal = (byte) => `\\${byte.toString(8)}`;

// Review r2 F-A: the lane synced dev/build after its commit a, and dev/build took a later, so dev/build and the lane
// have two merge bases. z changed only in a, which has landed, whichever base git prints first.
for (const d1Newer of [true, false]) {
  test(`N18 a criss-cross history does not make a landed change look unlanded (${d1Newer ? "D1" : "a"} printed first)`, (t) => {
    const repo = integrationRepo(t, "dev/build");
    commitFiles(repo, "z", { "functions/src/z.js": "v0\n" });
    const d0 = git(repo, "rev-parse", "HEAD");
    const stamp = (s) => { process.env.GIT_COMMITTER_DATE = `${s} +0000`; process.env.GIT_AUTHOR_DATE = `${s} +0000`; };
    t.after(() => { delete process.env.GIT_COMMITTER_DATE; delete process.env.GIT_AUTHOR_DATE; });
    git(repo, "checkout", "-q", "-b", "lane");
    stamp(d1Newer ? "1700000100" : "1700000300");
    const a = commitFiles(repo, "A code", { "functions/src/z.js": "v1\n" });
    git(repo, "checkout", "-q", "dev/build");
    stamp(d1Newer ? "1700000200" : "1700000100");
    commitFiles(repo, "D1 docs", { "docs/d1.md": "# d1\n" });
    git(repo, "checkout", "-q", "lane");
    stamp("1700000400");
    nohook(repo, "merge", "--no-ff", "-m", "sync dev/build", "dev/build");
    const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
    ok(link(repo, `${d0}..${a2}`));
    commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
    ok(link(repo, `${a2}..HEAD`, { self: true }));
    git(repo, "checkout", "-q", "dev/build");
    stamp("1700000500");
    nohook(repo, "merge", "--no-ff", "-m", "merge a", a);
    commitFiles(repo, "dev/build fixes z", { "functions/src/z.js": "v2\n" });
    assert.equal(git(repo, "merge-base", "--all", "HEAD", a2).split("\n").length, 2);
    pickRefusedEverywhere(repo, "lane", (r) => git(r, "checkout", "lane", "--", "functions/src/z.js"), /not docs or tests:\n\s*functions\/src\/z\.js/);
  });
}

// Review r2 F-B: names that are not UTF-8 are compared as git's bytes, so they cannot collide or slip past the self check.
test("N19 a code file whose name is not UTF-8 is still judged (N16 shape)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  rawWrite(repo, "functions/src/z", 0xff, "v0\n");
  commitFiles(repo, "z", {});
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  rawWrite(repo, "functions/src/z", 0xff, "v1\n");
  const a = commitFiles(repo, "A code", {});
  const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a2}`));
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a2}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  nohook(repo, "merge", "--no-ff", "-m", "merge a", a);
  rawWrite(repo, "functions/src/z", 0xff, "v2\n");
  commitFiles(repo, "dev/build fixes z", {});
  pickRefusedEverywhere(repo, "lane", (r) => bashIn(r, `git checkout lane -- "$(printf 'functions/src/z${octal(0xff)}.js')"`),
    /not docs or tests:\n\s*functions\/src\/z/);
});

test("N19b a stale pick whose name is not UTF-8 does not collide with another such name a link changed (N9 shape)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  rawWrite(repo, "functions/src/", 0xff, "old\n");
  commitFiles(repo, "ff", {});
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  rawWrite(repo, "functions/src/", 0xfe, "harmless\n");
  const a = commitFiles(repo, "A code", {});
  ok(link(repo, `${d0}..${a}`));
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  rawWrite(repo, "functions/src/", 0xff, "new\n");
  commitFiles(repo, "dev/build fixes ff", {});
  pickRefusedEverywhere(repo, "lane", (r) => bashIn(r, `git checkout lane -- "$(printf 'functions/src/${octal(0xff)}.js')"`),
    /the merge lands paths no chain link changed \(a stale copy from the lane\):\n\s*.*functions\/src\//);
});

// Attack 4 F-D: in a UTF-8 locale bash's read -d '' swallows the NUL after a name that ends in a UTF-8 lead byte and
// drops the next record, so a file after such a name went unjudged. Every NUL-reading loop now runs under LC_ALL=C.
function inUtf8Locale(t) {
  const saved = { LC_ALL: process.env.LC_ALL, LANG: process.env.LANG };
  process.env.LC_ALL = "C.UTF-8";
  process.env.LANG = "C.UTF-8";
  t.after(() => { for (const k of Object.keys(saved)) { if (saved[k] === undefined) delete process.env[k]; else process.env[k] = saved[k]; } });
}
const rawPath = (repo, latin1) => Buffer.concat([Buffer.from(`${repo}/`), Buffer.from(latin1, "latin1")]);
function rawFile(repo, latin1, content) {
  fs.mkdirSync(rawPath(repo, latin1.slice(0, latin1.lastIndexOf("/"))), { recursive: true });
  fs.writeFileSync(rawPath(repo, latin1), content);
}

test("N20 a self receipt does not hide a code file behind names that end in a UTF-8 lead byte", (t) => {
  inUtf8Locale(t);
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  rawFile(repo, "docs/a\xc3", "# a\n");
  rawFile(repo, "functions/src/evil\xc3", "module.exports = 'evil';\n");
  const c = commitFiles(repo, "docs, a test and code", { "functions/test/w.test.js": jsTests("w") });
  const r = link(repo, `${d0}..${c}`, { self: true });
  assert.notEqual(r.status, 0, outputOf(r));
  assert.match(r.stderr, /not docs or tests:\n\s*functions\/src\/evil/);
});

test("N20b a chain does not land a hooks file revert behind names that end in a UTF-8 lead byte", (t) => {
  inUtf8Locale(t);
  const repo = integrationRepo(t, "dev/build");
  const z = "docs/a\xc3z/hooks/h\xc3";
  rawFile(repo, z, "v0\n");
  commitFiles(repo, "z", {});
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  rawFile(repo, z, "v1\n");
  const a = commitFiles(repo, "A hooks", {});
  const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a2}`));
  rawFile(repo, "docs/a\xc3", "# a\n");
  rawFile(repo, "docs/b\xc3", "# b\n");
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a2}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  nohook(repo, "merge", "--no-ff", "-m", "merge a", a);
  rawFile(repo, z, "v2\n");
  commitFiles(repo, "dev/build fixes the hook", {});
  pickRefusedEverywhere(repo, "lane", (r) => bashIn(r, `git checkout lane -- "$(printf 'docs/a\\303z/hooks/h\\303')"`),
    /not docs or tests:\n\s*.*hooks/);
});

test("N12 a link file whose name is not its head", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  fs.renameSync(path.join(receiptDir(repo), `${a}.json`), path.join(receiptDir(repo), `${a2}.json`));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a2}..${b}`));
  git(repo, "checkout", "-q", "dev/build");
  refusedEverywhere(repo, "lane", new RegExp(`${a2}\\.json does not end at ${a2.slice(0, 12)}`));
});

test("R1 record refuses an empty range", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  const r = link(repo, `${d0}..${d0}`);
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /range .* is empty/);
  assert.equal(fs.existsSync(path.join(receiptDir(repo), `${d0}.json`)), false);
});

test("R3 record --self refuses a head an independent receipt rejected", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { verdict: "REQUEST_CHANGES" }));
  const r = link(repo, `${d0}..${a}`, { self: true });
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /independent REQUEST_CHANGES receipt/);
  assert.equal(fs.existsSync(path.join(receiptDir(repo), `${a}.self.json`)), false);
});

test("R3b record --self may still record its own REQUEST_CHANGES beside an independent one", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { verdict: "REQUEST_CHANGES" }));
  ok(link(repo, `${d0}..${a}`, { self: true, verdict: "REQUEST_CHANGES" }));
});
