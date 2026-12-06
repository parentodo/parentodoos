// The receipt gate judges a landing with the tools of the commit it lands on, never with the merged checkout's copy
// (issue #129). Limit: git runs the hook files themselves from core.hooksPath in the checkout, so a lane that edits a
// hook stub or what it sources before the handoff is caught only by the independent review those paths require.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { armedRepo, gitIn, output } = require("./git-hooks.fixture.js");
const { spawnSync } = require("node:child_process");
const { REVIEWER, AUTHOR, stampReport, laneReport, gitEnv } = require("../review/review-receipt.fixture.js");

const EXIT_0 = "#!/bin/bash\nexit 0\n";

// The armed clone with a main branch to merge into (dev/build also needs a merge gate), and a lane that turns the
// given receipt tools into "exit 0" and adds code, with no receipt.
function laneDisarms(t, tools) {
  const fixture = armedRepo(t);
  const lane = gitIn(fixture.wt);
  for (const tool of tools) fs.writeFileSync(path.join(fixture.wt, "scripts/review", tool), EXIT_0);
  lane.commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  return fixture;
}

test("pre-push judges a pushed dev/build with the remote tip's check-review-receipts.sh: a lane that makes it exit 0 is still refused (the hook stub stays the trust root)", (t) => {
  const { git, ok } = laneDisarms(t, ["check-review-receipts.sh", "review-receipt.sh"]);
  const before = ok("rev-parse", "fixture/dev/build");
  ok("merge", "-q", "--ff-only", "fix/lane");
  const pushed = git("push", "fixture", "dev/build");
  assert.notEqual(pushed.status, 0, output(pushed));
  assert.match(output(pushed), /PUSH-RECEIPT: .* go to dev\/build without an APPROVE review receipt/);
  assert.match(output(pushed), /feat\(functions\): a/);
  assert.equal(ok("rev-parse", "fixture/dev/build"), before, "the remote did not move");
});

test("git merge judges with the receipt tool of the commit it merges into: a lane that makes review-receipt.sh exit 0 is still refused", (t) => {
  const { git, ok } = laneDisarms(t, ["review-receipt.sh"]);
  ok("checkout", "-q", "-b", "main");
  const merged = git("merge", "--no-ff", "-m", "Merge fix/lane", "fix/lane");
  assert.notEqual(merged.status, 0, output(merged));
  assert.match(output(merged), /no receipt for/);
});

test("git commit of a merge in progress judges with the receipt tool of HEAD: a lane that makes review-receipt.sh exit 0 is still refused", (t) => {
  const { git, ok } = laneDisarms(t, ["review-receipt.sh"]);
  ok("checkout", "-q", "-b", "main");
  ok("merge", "-q", "--no-commit", "--no-ff", "fix/lane");
  const committed = git("commit", "--no-edit");
  assert.notEqual(committed.status, 0, output(committed));
  assert.match(output(committed), /no receipt for/);
  assert.equal(git("rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "the merge is still in progress");
});

test("a receipted lane that changes review-receipt.sh merges, judged by the tool it replaces", (t) => {
  const { repo, wt, git, ok } = armedRepo(t);
  const lane = gitIn(wt);
  const start = ok("rev-parse", "HEAD");
  fs.appendFileSync(path.join(wt, "scripts/review/review-receipt.sh"), "# a reviewed edit\n");
  const head = lane.commit("functions/src/a.js", "module.exports = 1;\n", "feat(review): a reviewed edit");
  fs.appendFileSync(path.join(repo, ".git/info/exclude"), "/report.md\n/lane-*.md\n");
  fs.writeFileSync(path.join(repo, "report.md"), "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\n✔ Test run with 4 tests in 1 suite passed after 0.200 seconds.\n");
  stampReport(repo, head);
  // The clone's own tool: it is dev/build's, so record takes it as current.
  const receipt = spawnSync("bash", ["scripts/review/review-receipt.sh", "record", "--range", `${start}..${head}`, "--allow-non-head",
    "--reviewer", REVIEWER, "--author", AUTHOR, "--evidence", laneReport(repo, head), "--verdict", "APPROVE", "--report", path.join(repo, "report.md")],
    { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.equal(receipt.status, 0, receipt.stderr);
  ok("checkout", "-q", "-b", "main");
  const merged = git("merge", "--no-ff", "-m", "Merge fix/lane", "fix/lane");
  assert.equal(merged.status, 0, output(merged));
});
