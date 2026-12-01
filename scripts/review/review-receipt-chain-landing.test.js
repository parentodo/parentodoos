const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { git, commit, commitFiles, checkRange, outputOf, integrationRepo, sh, hooksPath, jsTests } = require("./review-receipt.fixture.js");
const { ok, link, refusedEverywhere, pickRefusedEverywhere, nohook, bashIn } = require("./review-receipt-chain.fixture.js");

// What a chain lands is judged as a whole (receipt-chain.sh chain_landing_ok, lib/chain-landing.js): review r1 of
// fdab7028 and attacks 3 and 4 found the ways a chain landed bytes no reviewer read.

// A file whose name is given as latin1, so it may hold bytes that are not UTF-8.
const rawPath = (repo, latin1) => Buffer.concat([Buffer.from(`${repo}/`), Buffer.from(latin1, "latin1")]);
function rawFile(repo, latin1, content) {
  fs.mkdirSync(rawPath(repo, latin1.slice(0, latin1.lastIndexOf("/"))), { recursive: true });
  fs.writeFileSync(rawPath(repo, latin1), content);
}

// Finding 1 of review r1: the landed head is strictly inside an independent last link. x adds code that h removes, so
// the reviewed diff a..h never shows it. Only a receipt that ends exactly at the landed head can end a chain.
test("N15 a head strictly inside an independent last link does not land", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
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
  git(repo, "checkout", "-q", "-b", "fix/lane");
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
  ok(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane"));
  git(repo, "checkout", "fix/lane", "--", "functions/src/z.js");
  const hook = sh(repo, "commit", "-m", "merge lane");
  assert.notEqual(hook.status, 0, outputOf(hook));
  // The keep-both rule runs before any receipt or chain lookup in both modes: a lower link that changed z must not
  // make this pick (which drops dev/build's fix) look reviewed.
  const reason = /must keep both sides[^\n]*functions\/src\/z\.js/;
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
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${d0}..${b}`));
  commitFiles(repo, "C test", { "functions/test/t.test.js": jsTests("base", "lane") });
  ok(link(repo, `${b}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "dev/build test", { "functions/test/t.test.js": jsTests("base", "devfix regression") });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane");
  git(repo, "checkout", "fix/lane", "--", "functions/test/t.test.js");
  const hook = sh(repo, "commit", "-m", "merge lane");
  assert.notEqual(hook.status, 0, outputOf(hook));
  assert.match(outputOf(hook), /must keep both sides[^\n]*functions\/test\/t\.test\.js/);
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0);
  assert.match(outputOf(range), /must keep both sides[^\n]*functions\/test\/t\.test\.js/);
});

// Finding 3: a chain in the plain path is judged on what lands, base..rev, as a single self receipt is. X merges the
// lane into a train and takes the lane's stale z, so the self link a..X shows only docs.
test("N17 a train merge does not land a stale code pick through a self chain", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "old\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { self: true }));
  git(repo, "checkout", "-q", "-b", "fix/k", d0);
  const t1 = commitFiles(repo, "T1 fixes z", { "functions/src/z.js": "new\n" });
  ok(link(repo, `${d0}..${t1}`));
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-commit", "--no-ff", "fix/lane"));
  git(repo, "checkout", "fix/lane", "--", "functions/src/z.js");
  fs.writeFileSync(path.join(repo, "docs", "m.md"), "# m\n");
  git(repo, "add", "-A");
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  ok(link(repo, `${a}..HEAD`, { self: true }));
  const range = checkRange(repo, `${d0}..HEAD`);
  assert.notEqual(range.status, 0, outputOf(range));
  // The merge adds docs/m.md of its own, which the own-content rule refuses before any chain lookup. The chain's
  // landing judgment still runs for the shapes no merge-shape rule covers (the octopus in N17b).
  assert.match(outputOf(range), /may not add content of its own[\s\S]*docs\/m\.md/);
});

test("N17b an octopus merge does not land a stale code pick through a self chain", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "old\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const a = commitFiles(repo, "A docs", { "docs/a.md": "# a\n" });
  ok(link(repo, `${d0}..${a}`, { self: true }));
  git(repo, "checkout", "-q", "-b", "side", d0);
  commitFiles(repo, "S docs", { "docs/s.md": "# s\n" });
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "dev/build fixes z", { "functions/src/z.js": "new\n" });
  const before = git(repo, "rev-parse", "HEAD");
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-commit", "--no-ff", "fix/lane", "side"));
  git(repo, "checkout", "fix/lane", "--", "functions/src/z.js");
  ok(sh(repo, "commit", "--no-verify", "-m", "octopus"));
  ok(link(repo, `${a}..HEAD`, { self: true }));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0, outputOf(range));
  // The octopus is refused before landing judgment (the OCTOPUS rule refuses any merge of more than two parents, which
  // is stricter than naming the stale file), so any refusal that stops it is enough.
  assert.match(outputOf(range), /OCTOPUS|functions\/src\/z\.js/);
});

// Review r2 F-A: the lane synced dev/build after its commit a, and dev/build took a later, so dev/build and the lane
// have two merge bases. z changed only in a, which has landed, whichever base git prints first.
for (const d1Newer of [true, false]) {
  test(`N18 a criss-cross history does not make a landed change look unlanded (${d1Newer ? "D1" : "a"} printed first)`, (t) => {
    const repo = integrationRepo(t, "dev/build");
    commitFiles(repo, "z", { "functions/src/z.js": "v0\n" });
    const d0 = git(repo, "rev-parse", "HEAD");
    const stamp = (s) => { process.env.GIT_COMMITTER_DATE = `${s} +0000`; process.env.GIT_AUTHOR_DATE = `${s} +0000`; };
    t.after(() => { delete process.env.GIT_COMMITTER_DATE; delete process.env.GIT_AUTHOR_DATE; });
    git(repo, "checkout", "-q", "-b", "fix/lane");
    stamp(d1Newer ? "1700000100" : "1700000300");
    const a = commitFiles(repo, "A code", { "functions/src/z.js": "v1\n" });
    git(repo, "checkout", "-q", "dev/build");
    stamp(d1Newer ? "1700000200" : "1700000100");
    commitFiles(repo, "D1 docs", { "docs/d1.md": "# d1\n" });
    git(repo, "checkout", "-q", "fix/lane");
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
    pickRefusedEverywhere(repo, "fix/lane", (r) => git(r, "checkout", "fix/lane", "--", "functions/src/z.js"), /must keep both sides[^\n]*functions\/src\/z\.js/);
  });
}

// Review r2 F-B: names that are not UTF-8 are compared as git's bytes, so they cannot collide or slip past the self check.
test("N19 a code file whose name is not UTF-8 is still judged (N16 shape)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  rawFile(repo, "functions/src/z\xff.js", "v0\n");
  commitFiles(repo, "z", {});
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  rawFile(repo, "functions/src/z\xff.js", "v1\n");
  const a = commitFiles(repo, "A code", {});
  const a2 = commitFiles(repo, "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a2}`));
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a2}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  nohook(repo, "merge", "--no-ff", "-m", "merge a", a);
  rawFile(repo, "functions/src/z\xff.js", "v2\n");
  commitFiles(repo, "dev/build fixes z", {});
  pickRefusedEverywhere(repo, "fix/lane", (r) => bashIn(r, `git checkout fix/lane -- "$(printf 'functions/src/z\\377.js')"`),
    /not docs or tests:\n\s*functions\/src\/z/);
});

test("N19b a stale pick whose name is not UTF-8 does not collide with another such name a link changed (N9 shape)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  rawFile(repo, "functions/src/\xff.js", "old\n");
  commitFiles(repo, "ff", {});
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  rawFile(repo, "functions/src/\xfe.js", "harmless\n");
  const a = commitFiles(repo, "A code", {});
  ok(link(repo, `${d0}..${a}`));
  commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a}..HEAD`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  rawFile(repo, "functions/src/\xff.js", "new\n");
  commitFiles(repo, "dev/build fixes ff", {});
  pickRefusedEverywhere(repo, "fix/lane", (r) => bashIn(r, `git checkout fix/lane -- "$(printf 'functions/src/\\377.js')"`),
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
test("N20 a self receipt does not hide a code file behind names that end in a UTF-8 lead byte", (t) => {
  inUtf8Locale(t);
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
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
  git(repo, "checkout", "-q", "-b", "fix/lane");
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
  pickRefusedEverywhere(repo, "fix/lane", (r) => bashIn(r, `git checkout fix/lane -- "$(printf 'docs/a\\303z/hooks/h\\303')"`),
    /not docs or tests:\n\s*.*hooks/);
});

// The hook's receipt loop used to let one independent receipt of the merged lane's tip cover a merge that takes the
// lane's stale copy, because keeps_both_sides ran only in range mode. The hook must refuse that merge too.
test("N21 the hook refuses a pick that one independent receipt of the lane tip covers", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "z", { "functions/src/z.js": "old\n" });
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const a = commitFiles(repo, "A code", { "functions/src/z.js": "lane\n", "functions/src/a.js": "1\n" });
  const c = commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${d0}..${c}`));
  git(repo, "checkout", "-q", "dev/build");
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-ff", "-m", "merge a", a));
  commitFiles(repo, "dev/build fixes z", { "functions/src/z.js": "fixed\n" });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  ok(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane"));
  git(repo, "checkout", "fix/lane", "--", "functions/src/z.js");
  const reason = /must keep both sides[^\n]*functions\/src\/z\.js/;
  const hook = sh(repo, "commit", "-m", "merge lane");
  assert.notEqual(hook.status, 0, outputOf(hook));
  assert.match(outputOf(hook), reason);
  ok(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0);
  assert.match(outputOf(range), reason);
});
