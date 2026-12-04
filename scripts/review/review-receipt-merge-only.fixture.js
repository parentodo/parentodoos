const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { git, record, commitFiles, receiptDir, mergeThroughHook, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

const mergeOnly = (repo, range) => record(repo, range, "APPROVE", ["--merge-only"]);
const receiptPath = (repo, head) => path.join(receiptDir(repo), head + ".json");
const readReceipt = (repo, head) => JSON.parse(fs.readFileSync(receiptPath(repo, head), "utf8"));

function mergedLane(t, { parent = "full" } = {}) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const first = commitFiles(repo, "lane work 1", { "functions/src/lane.js": "module.exports = 1;\n" });
  const laneHead = commitFiles(repo, "lane work 2", { "functions/src/lane2.js": "module.exports = 2;\n" });
  if (parent === "full") assert.equal(record(repo, start + ".." + laneHead).status, 0);
  if (parent === "last-commit-only") assert.equal(record(repo, first + ".." + laneHead).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const devHead = commitFiles(repo, "dev/build work", { "functions/src/dev.js": "module.exports = 3;\n" });
  assert.equal(record(repo, start + ".." + devHead).status, 0);
  git(repo, "checkout", "-q", "fix/lane");
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
  const mergeHead = git(repo, "rev-parse", "HEAD");
  const recorded = mergeOnly(repo, devHead + ".." + mergeHead);
  assert.equal(recorded.status, 0, outputOf(recorded));
  assert.equal(readReceipt(repo, mergeHead).scope, "merge");
  return { repo, start, laneHead, devHead, mergeHead };
}

function rewrite(repo, head, change) {
  const receipt = readReceipt(repo, head);
  change(receipt);
  fs.writeFileSync(receiptPath(repo, head), JSON.stringify(receipt, null, 2));
}

module.exports = { mergeOnly, receiptPath, readReceipt, mergedLane, rewrite };
