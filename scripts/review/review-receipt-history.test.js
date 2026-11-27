const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { gitEnv, git, run, makeRepo, commit, commitFiles, record, receiptDir, copyPath, checkRange, checkerPath, outputOf, prePushTree } = require("./review-receipt.fixture.js");

const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};

// Pre-review attack r5 F1: git cuts parents at every commit a shallow file names (<common dir>/shallow, or the file
// GIT_SHALLOW_FILE names), also with replace refs off. A cut makes "is an ancestor" false, so the range walk stops at an
// unreceipted commit under the cut, and a lane receipt based on it covers it.
function unreceiptedLanding(t) {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  const before = git(repo, "rev-parse", "HEAD");
  const unreviewed = commit(repo, "unreviewed code straight on dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, unreviewed + ".." + head).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "lane");
  return { repo, before, unreviewed };
}

test("a shallow file refuses every receipt check, since its cut hides an unreceipted commit from the range", (t) => {
  const { repo, before, unreviewed } = unreceiptedLanding(t);
  const uncut = checkRange(repo, before + "..HEAD");
  assert.notEqual(uncut.status, 0);
  assert.ok(outputOf(uncut).includes(unreviewed.slice(0, 12)), outputOf(uncut));
  fs.writeFileSync(path.join(repo, ".git", "shallow"), unreviewed + "\n");
  const checked = checkRange(repo, before + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(checked.stderr, /^check-review-receipts: SHALLOW: /m);
  const verified = run(repo, ["verify", "--report", "HEAD"]);
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.match(verified.stderr, /^review-receipt: SHALLOW: /m);
});

test("GIT_SHALLOW_FILE refuses every receipt check, as a shallow file does", (t) => {
  const { repo, before, unreviewed } = unreceiptedLanding(t);
  const file = path.join(tmpDir(t, "shallow-"), "shallow");
  fs.writeFileSync(file, unreviewed + "\n");
  const checked = spawnSync("bash", [checkerPath, before + "..HEAD"], { cwd: repo, encoding: "utf8", env: gitEnv({ GIT_SHALLOW_FILE: file }) });
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(checked.stderr, /^check-review-receipts: SHALLOW: /m);
  const verified = run(repo, ["verify", "--report", "HEAD"], { GIT_SHALLOW_FILE: file });
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.match(verified.stderr, /^review-receipt: SHALLOW: /m);
});

// Pre-review attack r5, item 4: pre-push skips a commit for main that is already on the remote dev/build before it runs
// the checker, so only pre-push's own GIT_NO_REPLACE_OBJECTS keeps a replace ref from putting a commit there.
test("pre-push does not let main take an unreceipted commit that a replace ref puts under the remote dev/build", (t) => {
  const repo = makeRepo(t);
  const remote = tmpDir(t, "receipt-remote-");
  git(remote, "init", "-q", "--bare");
  git(repo, "remote", "add", "origin", remote);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "dev/build");
  const docs = commitFiles(repo, "docs on dev/build", { "docs/a.md": "a\n" });
  git(repo, "-c", "core.hooksPath=/dev/null", "push", "-q", "origin", "main", "dev/build");
  git(repo, "fetch", "-q", "origin");
  git(repo, "checkout", "-q", "main");
  const unreviewed = commit(repo, "unreviewed code on main");
  git(repo, "replace", "--graft", docs, base, unreviewed);
  const pushed = spawnSync("git", ["-c", "core.hooksPath=" + prePushTree(t), "push", "origin", "main"], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.notEqual(pushed.status, 0, outputOf(pushed));
  assert.match(outputOf(pushed), /PUSH-RECEIPT: /);
  assert.equal(git(remote, "rev-parse", "refs/heads/main"), base);
});

// Pre-review attack r5, item 4: the CI / --no-verify path runs the checker with no hook around it, so only the checker's
// own GIT_NO_REPLACE_OBJECTS keeps a replace ref from putting a new landing under REPORT_SINCE.
test("check-review-receipts run on its own does not let a replace ref skip a landing's report copy check", (t) => {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), here + "\n");
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  fs.rmSync(copyPath(repo, head, "reportSha256"));
  const since = fs.readFileSync(checkerPath, "utf8").match(/^REPORT_SINCE=([0-9a-f]{40})$/m)[1];
  git(repo, "replace", "--graft", since, ...git(repo, "rev-list", "--parents", "-n", "1", since).split(" ").slice(1), head);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "lane");
  const checked = checkRange(repo, base + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), /REPORT-COPY: /);
});

// Pre-review attack r6 F2: a git command that dies prints nothing, and a check that reads its output as a list of
// things to refuse reads that as nothing to refuse. Each check here deletes one object the check has to read.
const objectFile = (repo, sha) => path.join(repo, ".git", "objects", sha.slice(0, 2), sha.slice(2));

test("check-review-receipts refuses a range git cannot walk, instead of reading it as a range with no landings", (t) => {
  const { repo, before, unreviewed } = unreceiptedLanding(t);
  const empty = checkRange(repo, "HEAD..HEAD");
  assert.equal(empty.status, 0, outputOf(empty));
  assert.match(empty.stdout, /all 0 landings/);
  fs.rmSync(objectFile(repo, unreviewed));
  const checked = checkRange(repo, before + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(checked.stderr, /^check-review-receipts: WALK: /m);
});

// A merge on dev/build that adds content of its own (own.txt) is covered by no lane receipt. git reads the merge's
// combined diff to find that content; with the blob missing it prints nothing and dies.
function ownContentMerge(t) {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "lane");
  fs.writeFileSync(path.join(repo, "own.txt"), "content no lane had\n");
  git(repo, "add", "own.txt");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "merge lane with content of its own");
  const merge = git(repo, "rev-parse", "HEAD");
  const intact = checkRange(repo, base + "..HEAD");
  assert.notEqual(intact.status, 0, outputOf(intact));
  assert.match(outputOf(intact), /may not add content of its own/);
  fs.rmSync(objectFile(repo, git(repo, "rev-parse", merge + ":own.txt")));
  return { repo, base, merge };
}

test("a merge whose combined diff git cannot read is covered by no lane receipt", (t) => {
  const { repo, base } = ownContentMerge(t);
  const checked = checkRange(repo, base + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), /MERGE-DIFF: /);
});

test("verify-report does not check a merge's report through its merged parent when git cannot read the merge's diff", (t) => {
  const { repo, merge } = ownContentMerge(t);
  const reported = run(repo, ["verify-report", merge]);
  assert.notEqual(reported.status, 0, outputOf(reported));
  assert.match(reported.stderr, /MERGE-DIFF: /);
});

// Pre-review attack r6, not fixed in r6: git merge-base --is-ancestor exits 1 for "not an ancestor" and 128 when git
// fails, and the receipt checks read both as no. A commit-tree merge of a lane head that dev/build already holds is
// refused because that head is in its first parent (r4 P4). With the object of the merge that landed the lane missing,
// git still reads the new merge, both parents and their trees, but not the walk from the first parent to the lane.
function landedLaneMergedAgain(t) {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  commit(repo, "lane work");
  const lane = commit(repo, "more lane work");
  assert.equal(record(repo, base + ".." + lane).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "land the lane", "lane");
  const landing = git(repo, "rev-parse", "HEAD");
  commit(repo, "dev/build work");
  const tip = commit(repo, "more dev/build work");
  const merge = git(repo, "commit-tree", tip + "^{tree}", "-p", tip, "-p", lane, "-m", "merge the landed lane again");
  const verified = run(repo, ["verify", merge]);
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.match(verified.stderr, /is already in its first parent/);
  const reported = run(repo, ["verify-report", merge]);
  assert.notEqual(reported.status, 0, outputOf(reported));
  assert.match(reported.stderr, /no APPROVE receipt names/);
  fs.rmSync(objectFile(repo, landing));
  return { repo, lane, tip, merge };
}

test("a merge of a lane already in its first parent is covered by no receipt when git cannot walk the ancestry", (t) => {
  const { repo, tip, merge } = landedLaneMergedAgain(t);
  const verified = run(repo, ["verify", merge]);
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.match(verified.stderr, /^review-receipt: ANCESTRY: /m);
  const reported = run(repo, ["verify-report", merge]);
  assert.notEqual(reported.status, 0, outputOf(reported));
  assert.match(reported.stderr, /^review-receipt: ANCESTRY: /m);
  git(repo, "update-ref", "refs/heads/dev/build", merge);
  const checked = checkRange(repo, tip + "..dev/build");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), /ANCESTRY: /);
});

test("a receipt that names commits this clone lacks is about no commit here, and verify still reads the rest", (t) => {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), head + ".json"), "utf8"));
  const absent = "1".repeat(40);
  fs.writeFileSync(path.join(receiptDir(repo), absent + ".json"), JSON.stringify({ ...receipt, baseSha: "2".repeat(40), headSha: absent, range: "2".repeat(40) + ".." + absent }));
  const verified = run(repo, ["verify", "--report", head]);
  assert.equal(verified.status, 0, outputOf(verified));
  const elsewhere = commit(repo, "unreceipted work");
  const refused = run(repo, ["verify", elsewhere]);
  assert.notEqual(refused.status, 0, outputOf(refused));
  assert.doesNotMatch(refused.stderr, /ANCESTRY/);
});
