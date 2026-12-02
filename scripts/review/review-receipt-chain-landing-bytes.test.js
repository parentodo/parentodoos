const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const { git, commitFiles, outputOf, integrationRepo, jsTests } = require("./review-receipt.fixture.js");
const { ok, link, pickRefusedEverywhere, nohook, bashIn } = require("./review-receipt-chain.fixture.js");

// These four write a path whose name is not UTF-8, and APFS refuses such a name with EILSEQ, so they run only on a
// filesystem that keeps git's bytes (ext4, tmpfs). scripts/verify/preflight/checks-scripts.sh leaves this file out of
// its run and prints why while the checkout sits on APFS.

// A file whose name is given as latin1, so it may hold bytes that are not UTF-8.
const rawPath = (repo, latin1) => Buffer.concat([Buffer.from(`${repo}/`), Buffer.from(latin1, "latin1")]);
function rawFile(repo, latin1, content) {
  fs.mkdirSync(rawPath(repo, latin1.slice(0, latin1.lastIndexOf("/"))), { recursive: true });
  fs.writeFileSync(rawPath(repo, latin1), content);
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
