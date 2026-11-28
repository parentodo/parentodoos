const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, AUTHOR, git, run, record, recordSelf, commitFiles, receiptDir, mergeThroughHook, sh, outputOf, integrationRepo } = require("./review-receipt.fixture.js");
const { mergeOnly, receiptPath, readReceipt, mergedLane, rewrite } = require("./review-receipt-merge-only.fixture.js");

// What a merge-only receipt may name, what record --merge-only writes, and how the receipt travels. The checks that
// accept or refuse it for a landing are in review-receipt-merge-only.test.js.
test("a merge-only receipt covers only its own head, from the merged-in dev/build parent", (t) => {
  const lane = mergedLane(t);
  rewrite(lane.repo, lane.mergeHead, (receipt) => { receipt.baseSha = lane.start; receipt.range = lane.start + ".." + lane.mergeHead; });
  const interior = run(lane.repo, ["verify", "--base", lane.start, lane.laneHead]);
  fs.rmSync(receiptPath(lane.repo, lane.laneHead));
  const interiorAlone = run(lane.repo, ["verify", "--base", lane.start, lane.laneHead]);
  assert.notEqual(interiorAlone.status, 0, "a merge-only receipt of a later head must not cover the lane commits under it");
  assert.match(interiorAlone.stderr, /MERGE-ONLY: .* covers only its own head/);
  assert.equal(interior.status, 0, "the lane's own receipt covered it before");
  const own = run(lane.repo, ["verify", "--base", lane.start, lane.mergeHead]);
  assert.notEqual(own.status, 0);
  assert.match(own.stderr, /MERGE-ONLY: .* does not start at the merged-in parent/);
});

test("a merge-only receipt of a merge that takes another lane, not dev/build, is refused", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "other");
  const otherHead = commitFiles(repo, "unreviewed lane work", { "functions/src/other.js": "module.exports = 3;\n" });
  git(repo, "checkout", "-q", "-b", "lane", start);
  const laneHead = commitFiles(repo, "lane work", { "functions/src/lane.js": "module.exports = 1;\n" });
  assert.equal(record(repo, start + ".." + laneHead).status, 0);
  assert.equal(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-verify", "--no-ff", "-m", "merge other", "other").status, 0);
  const mergeHead = git(repo, "rev-parse", "HEAD");
  const refused = mergeOnly(repo, otherHead + ".." + mergeHead);
  assert.notEqual(refused.status, 0, "record must not write a merge-only receipt for a merge of unreviewed work");
  assert.match(refused.stderr, /MERGE-ONLY: .* is not in local dev\/build/);
  assert.equal(record(repo, otherHead + ".." + mergeHead).status, 0);
  rewrite(repo, mergeHead, (receipt) => { receipt.scope = "merge"; });
  const verified = run(repo, ["verify", "--base", otherHead, mergeHead]);
  assert.notEqual(verified.status, 0);
  assert.match(verified.stderr, /MERGE-ONLY: .* is not in local dev\/build/);
});

// Pre-review attack r6 F1: with no merge base the lane's own receipt was checked from nowhere, so a receipt of its last
// commit passed and the lane's root commit landed unreviewed.
test("a merge-only receipt is refused when the lane shares no history with dev/build", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const devHead = commitFiles(repo, "dev/build work", { "functions/src/dev.js": "module.exports = 3;\n" });
  git(repo, "checkout", "-q", "--orphan", "lane");
  git(repo, "rm", "-rfq", ".");
  const root = commitFiles(repo, "unreviewed root", { "functions/src/unreviewed.js": "module.exports = 0;\n" });
  const laneHead = commitFiles(repo, "reviewed work", { "functions/src/ok.js": "module.exports = 1;\n" });
  assert.equal(record(repo, root + ".." + laneHead).status, 0);
  assert.equal(sh(repo, "merge", "--no-verify", "--no-ff", "--allow-unrelated-histories", "-m", "merge dev/build", "dev/build").status, 0);
  const mergeHead = git(repo, "rev-parse", "HEAD");
  assert.equal(mergeOnly(repo, devHead + ".." + mergeHead).status, 0);
  const verified = run(repo, ["verify", "--base", devHead, mergeHead]);
  assert.notEqual(verified.status, 0, "the lane's own receipt leaves its root commit unreviewed");
  assert.match(verified.stderr, /MERGE-ONLY: .* shares no history with the merged-in parent/);
});

test("record --merge-only refuses a head that is no merge, a self receipt and a range that does not start at the merged-in parent", (t) => {
  const lane = mergedLane(t);
  const plain = run(lane.repo, ["record", "--merge-only", "--allow-non-head", "--range", lane.start + ".." + lane.laneHead, "--reviewer", REVIEWER, "--author", AUTHOR, "--verdict", "APPROVE", "--report", path.join(lane.repo, "report.md"), "--evidence", path.join(lane.repo, "report.md")]);
  assert.notEqual(plain.status, 0);
  assert.match(plain.stderr, /MERGE-ONLY: .* is not a merge of two parents/);
  const self = recordSelf(lane.repo, lane.devHead + ".." + lane.mergeHead, ["--merge-only"]);
  assert.notEqual(self.status, 0);
  assert.match(self.stderr, /MERGE-ONLY: a self receipt/);
  const wide = mergeOnly(lane.repo, lane.start + ".." + lane.mergeHead);
  assert.notEqual(wide.status, 0);
  assert.match(wide.stderr, /MERGE-ONLY: .* does not start at the merged-in parent/);
  assert.equal(readReceipt(lane.repo, lane.mergeHead).baseSha, lane.devHead, "a refused record leaves the receipt as it was");
});

// Forged receipts are enough for verify, which reads no report: a lane that merges dev/build again and again, with a
// merge-only receipt for each merge and a full receipt only at the bottom.
function chain(t, merges, { bottomReceipt = true } = {}) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const forge = (base, head, extra = {}) => {
    fs.mkdirSync(receiptDir(repo), { recursive: true });
    fs.writeFileSync(receiptPath(repo, head), JSON.stringify({ baseSha: base, headSha: head, range: base + ".." + head, reviewer: REVIEWER, author: AUTHOR, kind: "independent", verdict: "APPROVE", ...extra }, null, 2));
  };
  const tree = git(repo, "rev-parse", "HEAD^{tree}");
  let lane = git(repo, "commit-tree", tree, "-p", start, "-m", "lane work");
  if (bottomReceipt) forge(start, lane);
  let dev = start;
  for (let i = 0; i < merges; i += 1) {
    dev = git(repo, "commit-tree", tree, "-p", dev, "-m", "dev/build work " + i);
    const merge = git(repo, "commit-tree", tree, "-p", lane, "-p", dev, "-m", "merge dev/build " + i);
    forge(dev, merge, { scope: "merge" });
    lane = merge;
  }
  git(repo, "update-ref", "refs/heads/dev/build", dev);
  return { repo, dev, lane };
}

test("merge-only receipts in a row are accepted down to a full receipt, up to eight of them", (t) => {
  const three = chain(t, 3);
  const accepted = run(three.repo, ["verify", "--base", three.dev, three.lane]);
  assert.equal(accepted.status, 0, accepted.stderr);
  const bottomless = chain(t, 3, { bottomReceipt: false });
  const refused = run(bottomless.repo, ["verify", "--base", bottomless.dev, bottomless.lane]);
  assert.notEqual(refused.status, 0, "a row of merge-only receipts with no full receipt under it reviews no lane work");
  assert.match(refused.stderr, /MERGE-ONLY: .* has no APPROVE receipt of its own/);
  const eight = chain(t, 8);
  assert.equal(run(eight.repo, ["verify", "--base", eight.dev, eight.lane]).status, 0);
  const nine = chain(t, 9);
  const tooLong = run(nine.repo, ["verify", "--base", nine.dev, nine.lane]);
  assert.notEqual(tooLong.status, 0);
  assert.match(tooLong.stderr, /MERGE-ONLY: .* more than 8 merge-only receipts in a row/);
});

test("a merge-only receipt keeps its scope through export and import, and needs the lane's own receipt on the other clone too", (t) => {
  const lane = mergedLane(t);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-merge-only-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const clone = (name) => {
    const target = path.join(dir, name);
    git(dir, "clone", "-q", lane.repo, target);
    git(target, "checkout", "-q", "-b", "dev/build", "origin/dev/build");
    return target;
  };
  const exportOf = (range, name) => {
    const bundle = path.join(dir, name);
    const exported = run(lane.repo, ["export", range, "--out", bundle]);
    assert.equal(exported.status, 0, exported.stderr);
    return bundle;
  };
  const whole = clone("whole");
  const imported = run(whole, ["import", exportOf(lane.start + ".." + lane.mergeHead, "whole.tar")]);
  assert.equal(imported.status, 0, imported.stderr);
  assert.equal(readReceipt(whole, lane.mergeHead).scope, "merge");
  const merged = mergeThroughHook(whole, "lane");
  assert.equal(merged.status, 0, outputOf(merged));

  const mergeAlone = clone("merge-alone");
  assert.equal(run(mergeAlone, ["import", exportOf(lane.laneHead + ".." + lane.mergeHead, "merge.tar")]).status, 0);
  const refused = mergeThroughHook(mergeAlone, "lane");
  assert.notEqual(refused.status, 0, "the merge-only receipt alone must not let the other clone take the lane");
  assert.match(outputOf(refused), /MERGE-ONLY: .* has no APPROVE receipt of its own/);

  const badScope = path.join(dir, "bad");
  fs.mkdirSync(badScope);
  spawnTar(["-xf", exportOf(lane.laneHead + ".." + lane.mergeHead, "bad-src.tar"), "-C", badScope]);
  const file = path.join(badScope, lane.mergeHead + ".json");
  fs.writeFileSync(file, fs.readFileSync(file, "utf8").replace('"scope": "merge"', '"scope": "resolution"'));
  spawnTar(["--no-xattrs", "-cf", path.join(dir, "bad.tar"), "-C", badScope, "."]);
  const bad = run(clone("bad-clone"), ["import", path.join(dir, "bad.tar")]);
  assert.notEqual(bad.status, 0);
  assert.match(bad.stderr, /SCOPE: .* names a scope that is not "merge".*nothing was imported/);
});

function spawnTar(args) {
  const result = require("node:child_process").spawnSync("tar", args, { encoding: "utf8", env: { ...process.env, COPYFILE_DISABLE: "1" } });
  assert.equal(result.status, 0, result.stderr);
}
