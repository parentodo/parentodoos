const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { git, outputOf, integrationRepo, jsTests, gitEnv } = require("./review-receipt.fixture.js");
const { ok, link, pickRefusedEverywhere } = require("./review-receipt-chain.fixture.js");

// APFS refuses a name that is not UTF-8 with EILSEQ, so these names live only in git objects, the index and refs and
// never on disk: commits are built with plumbing and the merge under test is started in the index. The checks read
// names from git, never from the work tree, so they see the same bytes they would see in a checkout on ext4.

function plumb(repo, args, { input, env = gitEnv() } = {}) {
  const r = spawnSync("git", args, { cwd: repo, env, input });
  assert.equal(r.status, 0, `git ${args.join(" ")} failed: ${r.stderr}`);
  return r.stdout.toString().trim();
}

// A commit on branch that writes files, each name given as latin1 so it may hold bytes that are not UTF-8. With
// merged, the commit is git's --no-ff merge of merged into branch.
function commitOn(repo, branch, message, files = {}, merged) {
  const env = gitEnv({ GIT_INDEX_FILE: path.join(repo, ".git", "plumbing-index") });
  const tip = git(repo, "rev-parse", `refs/heads/${branch}`);
  plumb(repo, ["read-tree", merged ? plumb(repo, ["merge-tree", "--write-tree", tip, merged]) : tip], { env });
  for (const [name, content] of Object.entries(files)) {
    const oid = plumb(repo, ["hash-object", "-w", "--stdin"], { input: content });
    plumb(repo, ["update-index", "-z", "--index-info"], { env, input: Buffer.concat([Buffer.from(`100644 ${oid}\t${name}`, "latin1"), Buffer.alloc(1)]) });
  }
  const parents = merged ? ["-p", tip, "-p", merged] : ["-p", tip];
  const commit = plumb(repo, ["commit-tree", plumb(repo, ["write-tree"], { env }), ...parents, "-m", message]);
  plumb(repo, ["update-ref", `refs/heads/${branch}`, commit, tip]);
  return commit;
}

// git merge --no-commit --no-ff branch into HEAD (dev/build), in the index only.
function startMerge(repo, branch) {
  const merged = git(repo, "rev-parse", branch);
  plumb(repo, ["read-tree", plumb(repo, ["merge-tree", "--write-tree", "HEAD", merged])]);
  fs.writeFileSync(path.join(repo, ".git", "MERGE_HEAD"), `${merged}\n`);
  fs.writeFileSync(path.join(repo, ".git", "MERGE_MODE"), "no-ff");
  fs.writeFileSync(path.join(repo, ".git", "MERGE_MSG"), `Merge branch '${branch}'\n`);
}

// git checkout <branch> -- <name>, in the index only; name is latin1.
const pickInIndex = (branch, name) => (repo) => {
  const want = Buffer.from(name, "latin1");
  const listing = spawnSync("git", ["ls-tree", "-r", "-z", branch], { cwd: repo, env: gitEnv() }).stdout;
  const records = [];
  for (let at = 0; at < listing.length; ) {
    const end = listing.indexOf(0, at);
    records.push(listing.subarray(at, end));
    at = end + 1;
  }
  const entry = records.find((rec) => rec.subarray(rec.indexOf(9) + 1).equals(want));
  assert.ok(entry, `${branch} has no ${JSON.stringify(name)}`);
  plumb(repo, ["update-index", "-z", "--index-info"], { input: Buffer.concat([entry, Buffer.alloc(1)]) });
};

// Review r2 F-B: names that are not UTF-8 are compared as git's bytes, so they cannot collide or slip past the self check.
// The keep-both rule judges a stale pick before any receipt or chain lookup (as in N16 and N9), so the refusal must
// name the picked path.
test("N19 a code file whose name is not UTF-8 is still judged (N16 shape)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = commitOn(repo, "dev/build", "z", { "functions/src/z\xff.js": "v0\n" });
  git(repo, "branch", "fix/lane");
  const a = commitOn(repo, "fix/lane", "A code", { "functions/src/z\xff.js": "v1\n" });
  const a2 = commitOn(repo, "fix/lane", "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a2}`));
  const c = commitOn(repo, "fix/lane", "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a2}..${c}`, { self: true }));
  commitOn(repo, "dev/build", "merge a", {}, a);
  commitOn(repo, "dev/build", "dev/build fixes z", { "functions/src/z\xff.js": "v2\n" });
  pickRefusedEverywhere(repo, "fix/lane", pickInIndex("fix/lane", "functions/src/z\xff.js"),
    /must keep both sides[^\n]*functions\/src\/z\uFFFD\.js/, startMerge);
});

test("N19b a stale pick whose name is not UTF-8 does not collide with another such name a link changed (N9 shape)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = commitOn(repo, "dev/build", "ff", { "functions/src/\xff.js": "old\n" });
  git(repo, "branch", "fix/lane");
  const a = commitOn(repo, "fix/lane", "A code", { "functions/src/\xfe.js": "harmless\n" });
  ok(link(repo, `${d0}..${a}`));
  const c = commitOn(repo, "fix/lane", "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${a}..${c}`, { self: true }));
  commitOn(repo, "dev/build", "dev/build fixes ff", { "functions/src/\xff.js": "new\n" });
  pickRefusedEverywhere(repo, "fix/lane", pickInIndex("fix/lane", "functions/src/\xff.js"),
    /must keep both sides[^\n]*functions\/src\/\uFFFD\.js/, startMerge);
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
  git(repo, "branch", "fix/lane");
  const c = commitOn(repo, "fix/lane", "docs, a test and code", {
    "docs/a\xc3": "# a\n",
    "functions/src/evil\xc3": "module.exports = 'evil';\n",
    "functions/test/w.test.js": jsTests("w"),
  });
  const r = link(repo, `${d0}..${c}`, { self: true });
  assert.notEqual(r.status, 0, outputOf(r));
  assert.match(r.stderr, /not docs or tests:\n\s*functions\/src\/evil/);
});

test("N20b a chain does not land a hooks file revert behind names that end in a UTF-8 lead byte", (t) => {
  inUtf8Locale(t);
  const repo = integrationRepo(t, "dev/build");
  const z = "docs/a\xc3z/hooks/h\xc3";
  const d0 = commitOn(repo, "dev/build", "z", { [z]: "v0\n" });
  git(repo, "branch", "fix/lane");
  const a = commitOn(repo, "fix/lane", "A hooks", { [z]: "v1\n" });
  const a2 = commitOn(repo, "fix/lane", "A2 code", { "functions/src/a2.js": "1\n" });
  ok(link(repo, `${d0}..${a2}`));
  const c = commitOn(repo, "fix/lane", "C docs", { "docs/a\xc3": "# a\n", "docs/b\xc3": "# b\n", "docs/c.md": "# c\n" });
  ok(link(repo, `${a2}..${c}`, { self: true }));
  commitOn(repo, "dev/build", "merge a", {}, a);
  commitOn(repo, "dev/build", "dev/build fixes the hook", { [z]: "v2\n" });
  pickRefusedEverywhere(repo, "fix/lane", pickInIndex("fix/lane", z), /must keep both sides[^\n]*docs\/a\uFFFDz\/hooks\/h\uFFFD/, startMerge);
});
