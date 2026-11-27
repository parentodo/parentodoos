const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, AUTHOR, git, run, record, recordSelf, commitFiles, receiptDir, mergeThroughHook, sh, checkRange, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// A short merge review judges only how a lane resolved its merge of dev/build. Its receipt (record --merge-only, scope
// "merge") says nothing about the lane's own work, so it counts only on top of an APPROVE receipt of the merge's first
// parent, the lane head before the merge.
const mergeOnly = (repo, range) => record(repo, range, "APPROVE", ["--merge-only"]);
const receiptPath = (repo, head) => path.join(receiptDir(repo), head + ".json");
const readReceipt = (repo, head) => JSON.parse(fs.readFileSync(receiptPath(repo, head), "utf8"));

// dev/build and a lane each gain a commit, the lane merges dev/build through the hook, and the merge gets a merge-only
// receipt. parent: which receipt the lane head before the merge has.
function mergedLane(t, { parent = "full" } = {}) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const first = commitFiles(repo, "lane work 1", { "functions/src/lane.js": "module.exports = 1;\n" });
  const laneHead = commitFiles(repo, "lane work 2", { "functions/src/lane2.js": "module.exports = 2;\n" });
  if (parent === "full") assert.equal(record(repo, start + ".." + laneHead).status, 0);
  if (parent === "last-commit-only") assert.equal(record(repo, first + ".." + laneHead).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const devHead = commitFiles(repo, "dev/build work", { "functions/src/dev.js": "module.exports = 3;\n" });
  assert.equal(record(repo, start + ".." + devHead).status, 0);
  git(repo, "checkout", "-q", "lane");
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
  const mergeHead = git(repo, "rev-parse", "HEAD");
  const recorded = mergeOnly(repo, devHead + ".." + mergeHead);
  assert.equal(recorded.status, 0, outputOf(recorded));
  assert.equal(readReceipt(repo, mergeHead).scope, "merge");
  return { repo, start, laneHead, devHead, mergeHead };
}

// The three places that accept a receipt for the merge: range mode along the lane line, verify-merge when dev/build
// takes the lane, and range mode over that landing afterwards. verify-report reads the reports behind the receipt.
// The hook and range mode run verify and then the report check, so each verify path is also asked alone, with the base
// its caller gives it: the merge's first parent, merge-base(dev/build, lane), and the landing's first parent.
function everyCheck({ repo, laneHead, devHead, mergeHead }) {
  const laneLine = checkRange(repo, laneHead + ".." + mergeHead);
  const report = run(repo, ["verify-report", mergeHead]);
  const verifyLaneLine = run(repo, ["verify", "--base", laneHead, mergeHead]);
  const verifyAsMerge = run(repo, ["verify", "--base", devHead, mergeHead]);
  git(repo, "checkout", "-q", "dev/build");
  const hook = mergeThroughHook(repo, "lane");
  if (hook.status !== 0) {
    sh(repo, "merge", "--abort");
    git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane", "lane");
  }
  const landed = checkRange(repo, devHead + "..HEAD");
  const verifyLanding = run(repo, ["verify", "--base", devHead, "HEAD"]);
  return { laneLine, verifyMerge: hook, landed, verifyReport: report, verifyLaneLine, verifyAsMerge, verifyLanding };
}
const statuses = (checks) => Object.fromEntries(Object.entries(checks).map(([name, result]) => [name, result.status === 0 ? "accepts" : "refuses"]));
const all = (word) => ({ laneLine: word, verifyMerge: word, landed: word, verifyReport: word, verifyLaneLine: word, verifyAsMerge: word, verifyLanding: word });
const said = (checks) => Object.values(checks).map(outputOf).join("\n---\n");

test("a merge-only receipt over a lane with no receipt of its own is refused by every check", (t) => {
  const checks = everyCheck(mergedLane(t, { parent: "none" }));
  assert.deepEqual(statuses(checks), all("refuses"), said(checks));
  for (const result of Object.values(checks)) assert.match(outputOf(result), /MERGE-ONLY: .* judges only the merge .* first parent [0-9a-f]{12} has no APPROVE receipt of its own/);
});

test("a merge-only receipt on top of the lane's own APPROVE receipt is accepted by every check", (t) => {
  const lane = mergedLane(t);
  const checks = everyCheck(lane);
  assert.deepEqual(statuses(checks), all("accepts"), said(checks));
  assert.match(checks.verifyReport.stdout, new RegExp("covers " + lane.laneHead), "verify-report reads the report of the lane's own receipt too");
  assert.match(checks.verifyReport.stdout, new RegExp("covers " + lane.mergeHead));
});

test("a merge-only receipt is refused when the lane's own receipt covers only its last commit", (t) => {
  const checks = everyCheck(mergedLane(t, { parent: "last-commit-only" }));
  assert.deepEqual(statuses(checks), all("refuses"), said(checks));
  assert.match(outputOf(checks.verifyMerge), /MERGE-ONLY: .* first parent [0-9a-f]{12} is not covered from where the lane left dev\/build/);
});

test("a full receipt recorded once after the merge still covers a lane with no receipt of its own", (t) => {
  const lane = mergedLane(t, { parent: "none" });
  fs.rmSync(receiptPath(lane.repo, lane.mergeHead));
  assert.equal(record(lane.repo, lane.devHead + ".." + lane.mergeHead).status, 0);
  assert.equal(readReceipt(lane.repo, lane.mergeHead).scope, undefined, "a receipt of the full range names no scope");
  const checks = everyCheck(lane);
  assert.deepEqual(statuses(checks), all("accepts"), said(checks));
});

function rewrite(repo, head, change) {
  const receipt = readReceipt(repo, head);
  change(receipt);
  fs.writeFileSync(receiptPath(repo, head), JSON.stringify(receipt, null, 2));
}

for (const [label, scope] of [["an unknown word", "merge "], ["an empty value", ""], ["full written out", "full"]]) {
  test("a receipt whose scope is " + label + " covers nothing", (t) => {
    const lane = mergedLane(t);
    rewrite(lane.repo, lane.mergeHead, (receipt) => { receipt.scope = scope; });
    const checks = everyCheck(lane);
    assert.deepEqual(statuses(checks), all("refuses"), said(checks));
    for (const result of Object.values(checks)) assert.match(outputOf(result), /SCOPE: .* names a scope that is not "merge"/);
  });
}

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
