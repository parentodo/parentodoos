const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { gitEnv, git, run, makeRepo, commit, record, receiptDir, copyPath, checkRange, outputOf, hooksPath } = require("./review-receipt.fixture.js");

const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};

const fastForward = (repo) => spawnSync("git", ["-c", "core.hooksPath=" + hooksPath, "merge", "--ff-only", "fix/lane"], { cwd: repo, encoding: "utf8", env: gitEnv() });

// Pre-review attack r5 F2: verify hands the covering receipt file back as its last output line. A store file whose name
// holds a newline made that line a relative path, and verify --report read it from the working directory.
function goodAndBadLanes(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "good");
  const good = commit(repo, "good lane");
  assert.equal(record(repo, base + ".." + good).status, 0);
  git(repo, "checkout", "-q", "-b", "fix/lane", base);
  const bad = commit(repo, "bad lane");
  assert.equal(record(repo, base + ".." + bad).status, 0);
  fs.rmSync(copyPath(repo, bad, "reportSha256"));
  fs.renameSync(path.join(receiptDir(repo), bad + ".json"), path.join(receiptDir(repo), "x\nevil.json"));
  git(repo, "checkout", "-q", "dev/build");
  return { repo, base, good, bad };
}

test("a receipt file whose name holds a newline does not land its lane with another lane's receipt", (t) => {
  const { repo, base, good } = goodAndBadLanes(t);
  fs.copyFileSync(path.join(receiptDir(repo), good + ".json"), path.join(repo, "evil.json"));
  const merged = fastForward(repo);
  assert.doesNotMatch(outputOf(merged), /are covered/);
  assert.match(outputOf(merged), /LANDING-RECEIPT: /);
  const checked = checkRange(repo, base + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
});

test("a receipt file whose name holds a newline covers nothing, and no check reads the relative path in its name", (t) => {
  const { repo, base, bad } = goodAndBadLanes(t);
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "fix/lane");
  const checked = checkRange(repo, base + "..HEAD");
  assert.notEqual(checked.status, 0);
  assert.doesNotMatch(outputOf(checked), /evil\.json/);
  assert.match(outputOf(checked), new RegExp("no receipt for " + bad));
});

test("a store file not named <headSha>.json or <headSha>.self.json covers nothing in verify or verify-report", (t) => {
  for (const rename of [() => "copy.json", (base) => base + ".json"]) {
    const repo = makeRepo(t);
    git(repo, "branch", "dev/build");
    const base = git(repo, "rev-parse", "HEAD");
    git(repo, "checkout", "-q", "-b", "fix/lane");
    const head = commit(repo, "lane work");
    assert.equal(record(repo, base + ".." + head).status, 0);
    fs.renameSync(path.join(receiptDir(repo), head + ".json"), path.join(receiptDir(repo), rename(base)));
    const verified = run(repo, ["verify", "--report", head]);
    assert.notEqual(verified.status, 0, outputOf(verified));
    assert.match(verified.stderr, new RegExp("no receipt for " + head));
    const reported = run(repo, ["verify-report", head]);
    assert.notEqual(reported.status, 0, outputOf(reported));
    assert.match(reported.stderr, /no APPROVE receipt names/);
  }
});

test("verify --report reads only a receipt file it scanned, even when the store path holds a newline", (t) => {
  const { repo, good, bad } = goodAndBadLanes(t);
  fs.renameSync(path.join(receiptDir(repo), "x\nevil.json"), path.join(receiptDir(repo), bad + ".json"));
  const store = path.join(tmpDir(t, "store-"), "st\nrel");
  fs.cpSync(receiptDir(repo), store, { recursive: true });
  fs.mkdirSync(path.join(repo, "rel"));
  fs.copyFileSync(path.join(store, good + ".json"), path.join(repo, "rel", bad + ".json"));
  const verified = run(repo, ["verify", "--report", bad], { PARENTODO_REVIEW_RECEIPTS_DIR: store });
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.match(verified.stderr, /is no receipt file that verify read from/);
});

test("a store file not named for its head does not cover a merge of its lane either", (t) => {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  fs.renameSync(path.join(receiptDir(repo), head + ".json"), path.join(receiptDir(repo), "copy.json"));
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "merge lane", "fix/lane");
  const checked = checkRange(repo, base + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), /no receipt for /);
});
