const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const { git, commit, commitFiles, record, checkRange, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

const short = (sha) => sha.slice(0, 12);

test("a landing over a history git cannot read is refused with the ANCESTRY message, even for a commit asked about itself", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const lost = commit(repo, "a commit whose object goes missing");
  const start = commit(repo, "start");
  git(repo, "checkout", "-q", "-b", "lane", start);
  const head = commitFiles(repo, "lane", { "functions/src/lane.js": "module.exports = 1;\n" });
  assert.equal(record(repo, `${start}..${head}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "merge lane", "lane");
  const merge = git(repo, "rev-parse", "HEAD");
  fs.rmSync(path.join(repo, ".git", "objects", lost.slice(0, 2), lost.slice(2)));

  const checked = checkRange(repo, `${start}..${merge}`);
  assert.equal(checked.status, 1, outputOf(checked));
  assert.ok(
    checked.stderr.includes(`ANCESTRY: git cannot tell whether ${short(start)} is an ancestor of ${short(start)}`),
    checked.stderr,
  );
});
