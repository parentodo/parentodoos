const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { gitEnv, git, run, makeRepo, commit, commitFiles, record, copyPath, checkRange, checkerPath, outputOf, prePushTree } = require("./review-receipt.fixture.js");

const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};

// Pre-review attack r5 F1: git cuts parents at every commit a shallow file names (<common dir>/shallow, or the file
// GIT_SHALLOW_FILE names), also with replace refs off. A cut makes "is an ancestor" false, so the range walk stops at an
// unreceipted commit under the cut, and a lane receipt based on it covers it.
function shallowLine(t) {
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
  const { repo, before, unreviewed } = shallowLine(t);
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
  const { repo, before, unreviewed } = shallowLine(t);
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
