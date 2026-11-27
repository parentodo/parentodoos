const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, AUTHOR, stampReport, laneReport, git, run, makeRepo, commit, commitFiles, receiptDir, sh, integrationRepo, landCopiesRule, legacyBefore } = require("./review-receipt.fixture.js");

// A receipt as a tool from before the report copies wrote it: paths, no reportSha256.
function copylessReceipt(repo, head) {
  const base = git(repo, "rev-parse", head + "^");
  stampReport(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), head + ".json"), JSON.stringify({ baseSha: base, headSha: head, range: base + ".." + head,
    reviewer: REVIEWER, author: AUTHOR, kind: "independent", verdict: "APPROVE", reportPath: path.join(repo, "report.md"), laneReportPath: laneReport(repo, head),
    laneStatus: "Lane-Status: DONE-VERIFIED head=" + head + " executed=4", recordedAt: new Date().toISOString() }, null, 2));
  return head;
}

// A lane with one commit and a copyless receipt, and the --no-ff merge that lands it on dev/build (a train).
function train(repo, name, { from = "dev/build", land = true } = {}) {
  git(repo, "checkout", "-q", "-b", name, from);
  const head = copylessReceipt(repo, commitFiles(repo, name + " work", { ["functions/src/" + name + ".js"]: "module.exports = 1;\n" }));
  git(repo, "checkout", "-q", "dev/build");
  if (land) git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge " + name, name);
  return head;
}

const readsPaths = (repo, head) => {
  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
};
const refused = (repo, head, why) => {
  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "a copyless receipt of " + head + " must not read its report paths");
  assert.match(result.stderr, /REPORT-COPY: .* has no reportSha256/);
  assert.match(result.stderr, why);
};
const cutoffOf = (repo) => {
  const result = legacyBefore(repo);
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
};

test("trains that land before the report copies are legacy and trains that land after are not, whatever their branch order", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const early = train(repo, "early");
  const late = train(repo, "branched-before-landed-after", { land: false });
  const beforeLanding = git(repo, "rev-parse", "refs/heads/dev/build");
  const { landing } = landCopiesRule(repo);
  assert.equal(cutoffOf(repo), beforeLanding, "LEGACY_BEFORE is the first-parent dev/build commit just before the landing");
  git(repo, "checkout", "-q", "branched-before-landed-after");
  refused(repo, late, /is not in the history of LEGACY_BEFORE/);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the late train", "branched-before-landed-after");
  const after = train(repo, "after");
  assert.equal(cutoffOf(repo), beforeLanding, "later landings do not move the cutoff");
  readsPaths(repo, early);
  const shown = new RegExp("is not in the history of LEGACY_BEFORE " + beforeLanding.slice(0, 12) + " \\(the dev/build commit before " + landing.slice(0, 12));
  refused(repo, late, shown);
  refused(repo, after, shown);
  refused(repo, copylessReceipt(repo, landing), shown);
});

test("until the report copies land, every dev/build commit is legacy and no lane commit is", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const landed = train(repo, "landed");
  const tip = git(repo, "rev-parse", "refs/heads/dev/build");
  const lane = train(repo, "unlanded", { land: false });
  assert.equal(cutoffOf(repo), tip);
  readsPaths(repo, landed);
  readsPaths(repo, copylessReceipt(repo, tip));
  refused(repo, lane, /is not in the history of LEGACY_BEFORE [0-9a-f]{12} \(local dev\/build, where the report copies have not landed yet\)/);
});

test("a lane that deletes or moves the marker in its own head stays after the cutoff, and so does dev/build after a delete and a second add", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const { before } = landCopiesRule(repo);
  git(repo, "checkout", "-q", "-b", "lane");
  git(repo, "mv", "scripts/review/lib/report-store.sh", "scripts/review/lib/moved.sh");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "move the marker away");
  const lane = copylessReceipt(repo, git(repo, "rev-parse", "HEAD"));
  assert.equal(cutoffOf(repo), before, "the cutoff is read from dev/build, not from the head under review");
  refused(repo, lane, /is not in the history of LEGACY_BEFORE/);

  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the lane that moved the marker", "lane");
  assert.equal(cutoffOf(repo), before, "a landing that removes the marker does not undo the first one");
  refused(repo, lane, /is not in the history of LEGACY_BEFORE/);
  landCopiesRule(repo);
  assert.equal(cutoffOf(repo), before, "a second add is not the landing that first added the rule");
  refused(repo, lane, /is not in the history of LEGACY_BEFORE/);
});

test("a clone with no local dev/build branch has no legacy receipt, and the refusal says how to get the branch", (t) => {
  const repo = makeRepo(t);
  const head = copylessReceipt(repo, commit(repo, "old landing"));
  git(repo, "update-ref", "refs/remotes/origin/dev/build", head);
  git(repo, "tag", "dev/build", head);
  refused(repo, head, /cannot be placed before the report copies, because this clone has no local dev\/build branch .*git fetch origin dev\/build:dev\/build/);
  const cutoff = legacyBefore(repo);
  assert.notEqual(cutoff.status, 0);
  assert.match(cutoff.stderr, /LEGACY-BEFORE: .*no local dev\/build branch/);
});

// The first-parent line of dev/build then runs through the lane, whose merge of dev/build is the oldest commit on it
// with the marker. Taken as the landing, it would make the lane's own head the cutoff.
test("a fast-forward of dev/build onto a lane that branched before the landing and merged dev/build after it leaves the cutoff where it was", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const lane = train(repo, "lane", { land: false });
  const { before } = landCopiesRule(repo);
  git(repo, "checkout", "-q", "lane");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge dev/build into lane", "dev/build");
  git(repo, "checkout", "-q", "dev/build");
  assert.equal(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "lane").status, 0);
  assert.equal(git(repo, "rev-parse", "dev/build^"), lane, "the lane head is now on the first-parent line of dev/build");
  assert.equal(cutoffOf(repo), before);
  refused(repo, lane, /is not in the history of LEGACY_BEFORE/);
});

test("a walk that cannot be read leaves nothing legacy", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const old = train(repo, "old");
  const { landing } = landCopiesRule(repo);
  const octopus = git(repo, "commit-tree", landing + "^{tree}", "-p", git(repo, "rev-parse", landing + "^"), "-p", git(repo, "rev-parse", landing + "^2"), "-p", old, "-m", "octopus landing");
  git(repo, "update-ref", "refs/heads/dev/build", octopus);
  refused(repo, old, /cannot be placed before the report copies, because git cannot read where they landed .*git log --first-parent refs\/heads\/dev\/build -- scripts\/review\/lib\/report-store\.sh/);
});
