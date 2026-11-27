const assert = require("node:assert/strict");
const test = require("node:test");
const { git, record, recordSelf, commitFiles, hooksPath, mergeThroughHook, sh, checkRange, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// A lane that merges dev/build into itself and then records dev/build..HEAD, as the order rule in
// docs/policies/operations/review-receipts.md says, holds a receipt whose base is the merge's second parent. When that
// merge is itself a landing (a fast-forward, or a range along the lane line), range mode checks it against its first
// parent and has to agree with verify-merge, which judged the same receipt when dev/build took the lane (4e8b7b54).
function laneThatMergedDevBuild(t, { laneReceipt }) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane work", { "functions/src/lane.js": "module.exports = 1;\n" });
  if (laneReceipt) assert.equal(record(repo, `${start}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const devHead = commitFiles(repo, "dev/build work", { "functions/src/dev.js": "module.exports = 2;\n" });
  assert.equal(record(repo, `${start}..${devHead}`).status, 0);
  git(repo, "checkout", "-q", "lane");
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
  const mergeHead = git(repo, "rev-parse", "HEAD");
  const recorded = record(repo, `${devHead}..${mergeHead}`);
  assert.equal(recorded.status, 0, outputOf(recorded));
  return { repo, laneHead, devHead, mergeHead };
}

for (const laneReceipt of [true, false]) {
  const lane = laneReceipt ? "with its own lane receipt" : "whose only receipt is the one recorded after the merge";
  test(`a lane merge receipted from its merged-in dev/build parent passes range mode and verify-merge, ${lane}`, (t) => {
    const { repo, laneHead, devHead, mergeHead } = laneThatMergedDevBuild(t, { laneReceipt });
    // Range mode reads the lane line before dev/build takes the lane: once it has, the lane counts as the integration
    // line and the merged-parent cover applies instead.
    const merge = checkRange(repo, `${laneHead}..${mergeHead}`);
    const fastForward = laneReceipt ? checkRange(repo, `${devHead}..${mergeHead}`) : merge;
    git(repo, "checkout", "-q", "dev/build");
    const landed = mergeThroughHook(repo, "lane");
    assert.deepEqual(
      { rangeMode: merge.status, fastForward: fastForward.status, verifyMerge: landed.status },
      { rangeMode: 0, fastForward: 0, verifyMerge: 0 },
      [merge, fastForward, landed].map(outputOf).join("\n---\n")
    );
    const after = checkRange(repo, `${devHead}..HEAD`);
    assert.equal(after.status, 0, outputOf(after));
  });
}

// A self receipt there is judged on what the lane adds to its merged-in parent, not on that parent's own code.
test("a docs lane self-receipted from its merged-in dev/build parent passes range mode and verify-merge", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane docs", { "docs/lane.md": "# lane\n" });
  assert.equal(recordSelf(repo, `${start}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const devHead = commitFiles(repo, "dev/build code", { "functions/src/dev.js": "module.exports = 2;\n" });
  assert.equal(record(repo, `${start}..${devHead}`).status, 0);
  git(repo, "checkout", "-q", "lane");
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
  const mergeHead = git(repo, "rev-parse", "HEAD");
  assert.equal(recordSelf(repo, `${devHead}..${mergeHead}`).status, 0);

  const merge = checkRange(repo, `${laneHead}..${mergeHead}`);
  git(repo, "checkout", "-q", "dev/build");
  const landed = mergeThroughHook(repo, "lane");
  assert.deepEqual({ rangeMode: merge.status, verifyMerge: landed.status }, { rangeMode: 0, verifyMerge: 0 }, [merge, landed].map(outputOf).join("\n---\n"));
});

// The merge lands, against its first parent, what its second parent has, and a receipt that starts there hides it. Off
// dev/build that side is unreviewed.
test("a lane merge receipted from a merged-in lane that is not on dev/build is refused by range mode and verify-merge", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "other");
  const otherHead = commitFiles(repo, "unreviewed lane work", { "functions/src/other.js": "module.exports = 3;\n" });
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane work", { "functions/src/lane.js": "module.exports = 1;\n" });
  assert.equal(record(repo, `${start}..${laneHead}`).status, 0);
  assert.equal(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge other", "other").status, 0);
  const mergeHead = git(repo, "rev-parse", "HEAD");
  assert.equal(record(repo, `${otherHead}..${mergeHead}`).status, 0);

  const merge = checkRange(repo, `${laneHead}..${mergeHead}`);
  git(repo, "checkout", "-q", "dev/build");
  const landed = mergeThroughHook(repo, "lane");
  assert.deepEqual({ rangeMode: merge.status, verifyMerge: landed.status }, { rangeMode: 1, verifyMerge: 1 }, [merge, landed].map(outputOf).join("\n---\n"));
  assert.match(merge.stderr, /wrong base/);
});

// On dev/build the merge is the other direction: a receipt from the merged lane head hides the dev/build change that the
// merge reverts by taking the lane's copy of a file (A1).
test("a dev/build merge receipted from the merged lane head is refused by range mode and verify-merge (A1)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "code", { "functions/src/c.js": "module.exports = 1;\n" });
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "docs lane", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${start}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const devHead = commitFiles(repo, "code change on dev/build", { "functions/src/c.js": "module.exports = 2;\n", "docs/dev.md": "# d\n" });
  assert.equal(record(repo, `${start}..${devHead}`).status, 0);
  git(repo, "config", "core.hooksPath", hooksPath);
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "lane").status, 0);
  git(repo, "checkout", "lane", "--", "functions/src/c.js");
  const hooked = sh(repo, "commit", "-m", "merge lane");
  assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge lane").status, 0);
  const mergeHead = git(repo, "rev-parse", "HEAD");
  assert.equal(recordSelf(repo, `${laneHead}..${mergeHead}`).status, 0, "laneHead..merge shows only docs/dev.md");

  const merge = checkRange(repo, `${devHead}..${mergeHead}`);
  assert.deepEqual({ rangeMode: merge.status, verifyMerge: hooked.status }, { rangeMode: 1, verifyMerge: 1 }, [merge, hooked].map(outputOf).join("\n---\n"));
  assert.ok(outputOf(merge).includes("functions/src/c.js"), outputOf(merge));
});
