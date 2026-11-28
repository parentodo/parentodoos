const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const { git, run, record, mergeThroughHook, sh, checkRange, outputOf } = require("./review-receipt.fixture.js");
const { receiptPath, readReceipt, mergedLane, rewrite } = require("./review-receipt-merge-only.fixture.js");

// record --merge-only against every place that accepts a receipt. The record, row and export cases are in
// review-receipt-merge-only-record.test.js.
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

for (const [label, scope] of [["an unknown word", "merge "], ["an empty value", ""], ["full written out", "full"]]) {
  test("a receipt whose scope is " + label + " covers nothing", (t) => {
    const lane = mergedLane(t);
    rewrite(lane.repo, lane.mergeHead, (receipt) => { receipt.scope = scope; });
    const checks = everyCheck(lane);
    assert.deepEqual(statuses(checks), all("refuses"), said(checks));
    for (const result of Object.values(checks)) assert.match(outputOf(result), /SCOPE: .* names a scope that is not "merge"/);
  });
}

