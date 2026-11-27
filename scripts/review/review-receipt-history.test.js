const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { gitEnv, git, run, makeRepo, commit, record, checkRange, checkerPath, outputOf } = require("./review-receipt.fixture.js");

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
