const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { REVIEWER, AUTHOR, stampReport, laneReport, git, run, makeRepo, commit, commitFiles, receiptDir, sh, integrationRepo, landCopiesRule, legacyBefore, checkRange, outputOf } = require("./review-receipt.fixture.js");

function copylessReceipt(repo, head) {
  const base = git(repo, "rev-parse", head + "^");
  stampReport(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), head + ".json"), JSON.stringify({ baseSha: base, headSha: head, range: base + ".." + head,
    reviewer: REVIEWER, author: AUTHOR, kind: "independent", verdict: "APPROVE", reportPath: path.join(repo, "report.md"), laneReportPath: laneReport(repo, head),
    laneStatus: "Lane-Status: DONE-VERIFIED head=" + head + " executed=4", recordedAt: new Date().toISOString() }, null, 2));
  return head;
}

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

const subdirOf = (repo) => {
  const dir = path.join(repo, "nested", "cwd");
  fs.mkdirSync(dir, { recursive: true });
  return dir;
};
const fromRoot = (repo) => repo;

function landingOrder(t, at) {
  const repo = integrationRepo(t, "dev/build");
  const early = train(repo, "early");
  const late = train(repo, "branched-before-landed-after", { land: false });
  const beforeLanding = git(repo, "rev-parse", "refs/heads/dev/build");
  const { landing } = landCopiesRule(repo);
  assert.equal(cutoffOf(at(repo)), beforeLanding, "LEGACY_BEFORE is the first-parent dev/build commit just before the landing");
  git(repo, "checkout", "-q", "branched-before-landed-after");
  refused(at(repo), late, /is not in the history of LEGACY_BEFORE/);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the late train", "branched-before-landed-after");
  const after = train(repo, "after");
  assert.equal(cutoffOf(at(repo)), beforeLanding, "later landings do not move the cutoff");
  readsPaths(at(repo), early);
  const shown = new RegExp("is not in the history of LEGACY_BEFORE " + beforeLanding.slice(0, 12) + " \\(the dev/build commit before " + landing.slice(0, 12));
  refused(at(repo), late, shown);
  refused(at(repo), after, shown);
  refused(at(repo), copylessReceipt(repo, landing), shown);
  const checked = checkRange(at(repo), landing + ".." + git(repo, "rev-parse", "refs/heads/dev/build"));
  assert.notEqual(checked.status, 0, "check-review-receipts must not read the paths of a landing after the copies");
  assert.match(outputOf(checked), /REPORT-COPY: .* has no reportSha256/);
}
test("trains that land before the report copies are legacy and trains that land after are not, whatever their branch order", (t) => landingOrder(t, fromRoot));
test("trains that land before the report copies are legacy and trains that land after are not, whatever their branch order, also when run from a subdirectory", (t) => landingOrder(t, subdirOf));

function notLandedYet(t, at) {
  const repo = integrationRepo(t, "dev/build");
  const landed = train(repo, "landed");
  const tip = git(repo, "rev-parse", "refs/heads/dev/build");
  const lane = train(repo, "unlanded", { land: false });
  assert.equal(cutoffOf(at(repo)), tip);
  readsPaths(at(repo), landed);
  readsPaths(at(repo), copylessReceipt(repo, tip));
  refused(at(repo), lane, /is not in the history of LEGACY_BEFORE [0-9a-f]{12} \(local dev\/build, where the report copies have not landed yet\)/);
}
test("until the report copies land, every dev/build commit is legacy and no lane commit is", (t) => notLandedYet(t, fromRoot));
test("until the report copies land, every dev/build commit is legacy and no lane commit is, also when run from a subdirectory", (t) => notLandedYet(t, subdirOf));

function markerMovedOrReadded(t, at) {
  const repo = integrationRepo(t, "dev/build");
  const { before } = landCopiesRule(repo);
  git(repo, "checkout", "-q", "-b", "fix/lane");
  git(repo, "mv", "scripts/review/lib/report-store.sh", "scripts/review/lib/moved.sh");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "move the marker away");
  const lane = copylessReceipt(repo, git(repo, "rev-parse", "HEAD"));
  assert.equal(cutoffOf(at(repo)), before, "the cutoff is read from dev/build, not from the head under review");
  refused(at(repo), lane, /is not in the history of LEGACY_BEFORE/);

  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the lane that moved the marker", "fix/lane");
  assert.equal(cutoffOf(at(repo)), before, "a landing that removes the marker does not undo the first one");
  refused(at(repo), lane, /is not in the history of LEGACY_BEFORE/);
  landCopiesRule(repo);
  assert.equal(cutoffOf(at(repo)), before, "a second add is not the landing that first added the rule");
  refused(at(repo), lane, /is not in the history of LEGACY_BEFORE/);
}
test("a lane that deletes or moves the marker in its own head stays after the cutoff, and so does dev/build after a delete and a second add", (t) => markerMovedOrReadded(t, fromRoot));
test("a lane that deletes or moves the marker in its own head stays after the cutoff, and so does dev/build after a delete and a second add, also when run from a subdirectory", (t) => markerMovedOrReadded(t, subdirOf));

const PATHSPEC_ENVS = ["GIT_LITERAL_PATHSPECS", "GIT_GLOB_PATHSPECS", "GIT_NOGLOB_PATHSPECS", "GIT_ICASE_PATHSPECS"];
function markerMovedOnDevBuild(t) {
  const repo = integrationRepo(t, "dev/build");
  const { before } = landCopiesRule(repo);
  git(repo, "checkout", "-q", "-b", "fix/lane");
  git(repo, "mv", "scripts/review/lib/report-store.sh", "scripts/review/lib/moved.sh");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "move the marker away");
  const lane = copylessReceipt(repo, git(repo, "rev-parse", "HEAD"));
  git(repo, "checkout", "-q", "dev/build");
  const tipBefore = git(repo, "rev-parse", "HEAD");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the lane that moved the marker", "fix/lane");
  return { repo, before, lane, landed: tipBefore + "..HEAD" };
}
test("a pathspec env var does not move LEGACY_BEFORE when the dev/build tip no longer holds the marker", (t) => {
  const { repo, before } = markerMovedOnDevBuild(t);
  for (const name of PATHSPEC_ENVS) {
    const cutoff = run(repo, ["legacy-before"], { [name]: "1" });
    assert.equal(cutoff.status, 0, name + ": " + cutoff.stderr);
    assert.equal(cutoff.stdout.trim(), before, name + "=1 must leave LEGACY_BEFORE at the dev/build commit before the landing");
  }
});
test("a pathspec env var does not let verify-report read the report path of a copyless lane after the landing", (t) => {
  const { repo, lane } = markerMovedOnDevBuild(t);
  for (const name of PATHSPEC_ENVS) {
    const result = run(repo, ["verify-report", lane], { [name]: "1" });
    assert.notEqual(result.status, 0, name + "=1 must not let a copyless receipt of " + lane + " read its report paths");
    assert.match(result.stderr, /REPORT-COPY: .* has no reportSha256/);
    assert.match(result.stderr, /is not in the history of LEGACY_BEFORE/);
  }
});
test("a pathspec env var does not let check-review-receipts cover a copyless landing after the copies", (t) => {
  const { repo, landed } = markerMovedOnDevBuild(t);
  for (const name of PATHSPEC_ENVS) {
    const checked = checkRange(repo, landed, { [name]: "1" });
    assert.notEqual(checked.status, 0, name + "=1 must not cover the copyless landing " + landed);
    assert.match(outputOf(checked), /REPORT-COPY: .* has no reportSha256/);
  }
});

function noDevBuildBranch(t, at) {
  const repo = makeRepo(t);
  const head = copylessReceipt(repo, commit(repo, "old landing"));
  git(repo, "update-ref", "refs/remotes/origin/dev/build", head);
  git(repo, "tag", "dev/build", head);
  refused(at(repo), head, /cannot be placed before the report copies, because this clone has no local dev\/build branch .*git fetch origin dev\/build:dev\/build/);
  const cutoff = legacyBefore(at(repo));
  assert.notEqual(cutoff.status, 0);
  assert.match(cutoff.stderr, /LEGACY-BEFORE: .*no local dev\/build branch/);
}
test("a clone with no local dev/build branch has no legacy receipt, and the refusal says how to get the branch", (t) => noDevBuildBranch(t, fromRoot));
test("a clone with no local dev/build branch has no legacy receipt, and the refusal says how to get the branch, also when run from a subdirectory", (t) => noDevBuildBranch(t, subdirOf));

function fastForwardOntoLane(t, at) {
  const repo = integrationRepo(t, "dev/build");
  const lane = train(repo, "fix/lane", { land: false });
  const { before } = landCopiesRule(repo);
  git(repo, "checkout", "-q", "fix/lane");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge dev/build into lane", "dev/build");
  git(repo, "checkout", "-q", "dev/build");
  assert.equal(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "fix/lane").status, 0);
  assert.equal(git(repo, "rev-parse", "dev/build^"), lane, "the lane head is now on the first-parent line of dev/build");
  assert.equal(cutoffOf(at(repo)), before);
  refused(at(repo), lane, /is not in the history of LEGACY_BEFORE/);
}
test("a fast-forward of dev/build onto a lane that branched before the landing and merged dev/build after it leaves the cutoff where it was", (t) => fastForwardOntoLane(t, fromRoot));
test("a fast-forward of dev/build onto a lane that branched before the landing and merged dev/build after it leaves the cutoff where it was, also when run from a subdirectory", (t) => fastForwardOntoLane(t, subdirOf));

function unreadableWalk(t, at) {
  const repo = integrationRepo(t, "dev/build");
  const old = train(repo, "old");
  const { landing } = landCopiesRule(repo);
  const octopus = git(repo, "commit-tree", landing + "^{tree}", "-p", git(repo, "rev-parse", landing + "^"), "-p", git(repo, "rev-parse", landing + "^2"), "-p", old, "-m", "octopus landing");
  git(repo, "update-ref", "refs/heads/dev/build", octopus);
  refused(at(repo), old, /cannot be placed before the report copies, because git cannot read where they landed .*git log --first-parent refs\/heads\/dev\/build -- ":\(top\)scripts\/review\/lib\/report-store\.sh"/);
}
test("a walk that cannot be read leaves nothing legacy", (t) => unreadableWalk(t, fromRoot));
test("a walk that cannot be read leaves nothing legacy, also when run from a subdirectory", (t) => unreadableWalk(t, subdirOf));

test("a first-parent walk that comes back empty while the dev/build tip holds the marker leaves nothing legacy", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const early = train(repo, "early");
  const late = train(repo, "late", { land: false });
  landCopiesRule(repo);
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the late train", "late");
  const stubDir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-empty-walk-"));
  t.after(() => fs.rmSync(stubDir, { recursive: true, force: true }));
  const realGit = spawnSync("bash", ["-c", "command -v git"], { encoding: "utf8" }).stdout.trim();
  fs.writeFileSync(path.join(stubDir, "git"), `#!/bin/bash\n[ "$1" = rev-list ] && [ "$2" = --first-parent ] && exit 0\nexec ${JSON.stringify(realGit)} "$@"\n`, { mode: 0o755 });
  const emptyWalk = { PATH: stubDir + ":" + process.env.PATH };
  const unreadable = /cannot be placed before the report copies, because git cannot read where they landed/;
  for (const head of [early, late]) {
    const result = run(subdirOf(repo), ["verify-report", head], emptyWalk);
    assert.notEqual(result.status, 0, "an empty walk must not make " + head + " legacy");
    assert.match(result.stderr, unreadable);
  }
  const cutoff = run(subdirOf(repo), ["legacy-before"], emptyWalk);
  assert.notEqual(cutoff.status, 0, "an empty walk has no LEGACY_BEFORE, not the dev/build tip: " + cutoff.stdout);
  assert.match(cutoff.stderr, /LEGACY-BEFORE: /);
});
