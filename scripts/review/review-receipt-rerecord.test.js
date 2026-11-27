const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { REVIEWER, AUTHOR, stampReport, gitEnv, git, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, integrationRepo } = require("./review-receipt.fixture.js");

// macOS /bin/bash is 3.2, which has no mapfile; the first draft of this script failed there, so every run uses it.
const rerecordPath = path.join(__dirname, "rerecord-copies.sh");
const rerecord = (repo, head, as = AUTHOR, cwd = repo) => spawnSync("/bin/bash", [rerecordPath, "--as", as, head], { cwd, encoding: "utf8", env: gitEnv() });
const sha256 = (file) => crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
const receiptFile = (repo, head, self = false) => path.join(receiptDir(repo), head + (self ? ".self.json" : ".json"));
const readReceipt = (file) => JSON.parse(fs.readFileSync(file, "utf8"));

// A receipt as review-receipt.sh wrote it before the report copies: the same fields, no reportSha256 or laneReportSha256.
function stripCopies(file) {
  const { reportSha256, laneReportSha256, ...old } = readReceipt(file);
  fs.writeFileSync(file, JSON.stringify(old, null, 2));
  return old;
}

function copylessLane(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  const recorded = record(repo, base + ".." + head);
  assert.equal(recorded.status, 0, recorded.stderr);
  const old = stripCopies(receiptFile(repo, head));
  const refused = run(repo, ["verify-report", head]);
  assert.match(refused.stderr, /REPORT-COPY: .* has no reportSha256/, "the stripped receipt must be refused before the re-record");
  return { repo, base, head, old };
}

test("rerecord-copies.sh gives a copyless independent receipt its report copies, and verify-report then passes", (t) => {
  const { repo, base, head, old } = copylessLane(t);
  const result = rerecord(repo, head);
  assert.equal(result.status, 0, result.stderr);
  const now = readReceipt(receiptFile(repo, head));
  assert.equal(now.reportSha256, sha256(old.reportPath));
  assert.equal(now.laneReportSha256, sha256(old.laneReportPath));
  for (const key of ["baseSha", "headSha", "reviewer", "author", "kind", "verdict", "reportPath", "laneReportPath"]) assert.equal(now[key], old[key], key);
  assert.equal(now.range, base + ".." + head);
  const verified = run(repo, ["verify-report", head]);
  assert.equal(verified.status, 0, verified.stderr);
  const again = rerecord(repo, head);
  assert.equal(again.status, 0, again.stderr);
  assert.match(again.stdout, /already has report copies/);
});

test("rerecord-copies.sh records a copyless self receipt with --self, and no author or lane report", (t) => {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commitFiles(repo, "docs change", { "docs/note.md": "a note\n" });
  const recorded = recordSelf(repo, base + ".." + head);
  assert.equal(recorded.status, 0, recorded.stderr);
  const old = stripCopies(receiptFile(repo, head, true));
  assert.match(run(repo, ["verify-report", head]).stderr, /REPORT-COPY: .* has no reportSha256/);
  const result = rerecord(repo, head, "lane-1");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /recorded self APPROVE receipt for [0-9a-f]{40} again/);
  const now = readReceipt(receiptFile(repo, head, true));
  assert.equal(now.kind, "self");
  assert.equal(now.reviewer, old.reviewer);
  assert.equal(now.reportSha256, sha256(old.reportPath));
  assert.equal(now.author, undefined);
  assert.equal(now.laneReportPath, undefined);
  assert.equal(fs.existsSync(receiptFile(repo, head)), false, "a self re-record writes no independent receipt");
  const verified = run(repo, ["verify-report", head]);
  assert.equal(verified.status, 0, verified.stderr);
});

// record cannot tell that a report changed after the review: it reads the file again and runs its rules on it.
test("a re-record reads the report as it is now: one that fails record's rules is refused, one that passes becomes the copy", (t) => {
  const { repo, head, old } = copylessLane(t);
  const reviewed = fs.readFileSync(old.reportPath, "utf8");
  const before = fs.readFileSync(receiptFile(repo, head));
  fs.writeFileSync(old.reportPath, "# independent review\n\n- recommendation: APPROVE\n\nReviewer: " + REVIEWER + "\n");
  const refused = rerecord(repo, head);
  assert.notEqual(refused.status, 0, "a report that no longer names the head must not be recorded");
  assert.match(refused.stderr, /REPORT-HEAD: the report does not name the commit it covers/);
  assert.deepEqual(fs.readFileSync(receiptFile(repo, head)), before, "a refused re-record leaves the receipt as it was");

  fs.writeFileSync(old.reportPath, reviewed + "\nEDITED AFTER REVIEW\n");
  const kept = rerecord(repo, head);
  assert.equal(kept.status, 0, kept.stderr);
  const now = readReceipt(receiptFile(repo, head));
  assert.match(fs.readFileSync(path.join(receiptDir(repo), "reports", now.reportSha256 + ".md"), "utf8"), /EDITED AFTER REVIEW/,
    "the copy is the report as it is at the re-record");
});

test("rerecord-copies.sh refuses a head with no receipt and a receipt value field() cannot read back", (t) => {
  const { repo, head } = copylessLane(t);
  const other = commit(repo, "more work");
  const none = rerecord(repo, other);
  assert.notEqual(none.status, 0);
  assert.match(none.stderr, /no receipt of [0-9a-f]{40} in /);

  const file = receiptFile(repo, head);
  fs.writeFileSync(file, JSON.stringify({ ...readReceipt(file), reportPath: "C:\\reviews\\r.md" }, null, 2));
  const escaped = rerecord(repo, head);
  assert.notEqual(escaped.status, 0);
  assert.match(escaped.stderr, /names reportPath with a backslash/);
});

test("only the lane that recorded a receipt records it again: --as must be its author, or a self receipt's reviewer", (t) => {
  const { repo, head } = copylessLane(t);
  const before = fs.readFileSync(receiptFile(repo, head));
  for (const as of [REVIEWER, "agent:test:other-lane"]) {
    const refused = rerecord(repo, head, as);
    assert.notEqual(refused.status, 0, as + " is not the lane that recorded the receipt");
    assert.match(refused.stderr, /RERECORD-OWNER: .* was recorded for the lane agent:test:author-1 \(its author\), not /);
  }
  const missing = spawnSync("/bin/bash", [rerecordPath, head], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.notEqual(missing.status, 0);
  assert.match(missing.stderr, /usage: rerecord-copies\.sh --as <lane id> <head>/);
  assert.deepEqual(fs.readFileSync(receiptFile(repo, head)), before);
});

test("rerecord-copies.sh refuses a receipt whose report paths are relative, which it would read from another directory", (t) => {
  const { repo, head } = copylessLane(t);
  const file = receiptFile(repo, head);
  fs.writeFileSync(file, JSON.stringify({ ...readReceipt(file), reportPath: "report.md" }, null, 2));
  const refused = rerecord(repo, head);
  assert.notEqual(refused.status, 0, "a relative path read from here may name a file nobody reviewed");
  assert.match(refused.stderr, /names reportPath report\.md, a relative path/);
});

test("a re-record that would change the lane status line is refused, and the receipt is left as it was", (t) => {
  const { repo, head, old } = copylessLane(t);
  const before = fs.readFileSync(receiptFile(repo, head));
  fs.appendFileSync(old.laneReportPath, "Lane-Status: DONE-VERIFIED head=" + head + " executed=999\n");
  const refused = rerecord(repo, head);
  assert.notEqual(refused.status, 0, "a lane report with a new status line is not the one reviewed");
  assert.match(refused.stderr, /RERECORD-CHANGED: .* would change laneStatus from "Lane-Status: DONE-VERIFIED head=[0-9a-f]{40} executed=4" to ".*executed=999"/);
  assert.deepEqual(fs.readFileSync(receiptFile(repo, head)), before);
  assert.deepEqual(fs.readdirSync(receiptDir(repo)).filter((name) => name.startsWith(".rerecord.")), [], "no temporary store is left behind");
});

test("a receipt with a review copy but no lane report copy is recorded again, not reported done", (t) => {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  const file = receiptFile(repo, head);
  const { laneReportSha256, ...partial } = readReceipt(file);
  fs.writeFileSync(file, JSON.stringify(partial, null, 2));
  const result = rerecord(repo, head);
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(result.stdout, /already has report copies/);
  assert.equal(readReceipt(file).laneReportSha256, sha256(partial.laneReportPath));
  assert.equal(run(repo, ["verify-report", head]).status, 0);
});

test("rerecord-copies.sh refuses a receipt whose kind does not match its file name", (t) => {
  const { repo, head } = copylessLane(t);
  const file = receiptFile(repo, head);
  fs.renameSync(file, receiptFile(repo, head, true));
  const refused = rerecord(repo, head);
  assert.notEqual(refused.status, 0, "an independent receipt under a self name must not be recorded as a self receipt");
  assert.match(refused.stderr, /KIND: .*\.self\.json is named as a self receipt but has kind "independent"/);
  assert.equal(fs.existsSync(receiptFile(repo, head)), false);
});

test("a re-record keeps a report hash the receipt already has: an edited report under it is refused", (t) => {
  for (const [kept, dropped, file] of [["reportSha256", "laneReportSha256", "reportPath"], ["laneReportSha256", "reportSha256", "laneReportPath"]]) {
    const repo = makeRepo(t);
    git(repo, "branch", "dev/build");
    const base = git(repo, "rev-parse", "HEAD");
    git(repo, "checkout", "-q", "-b", "lane");
    const head = commit(repo, "lane work");
    assert.equal(record(repo, base + ".." + head).status, 0);
    const receipt = receiptFile(repo, head);
    const { [dropped]: _, ...partial } = readReceipt(receipt);
    fs.writeFileSync(receipt, JSON.stringify(partial, null, 2));
    const before = fs.readFileSync(receipt);
    const text = fs.readFileSync(partial[file], "utf8");
    fs.writeFileSync(partial[file], "EDITED AFTER REVIEW\n" + text);
    const refused = rerecord(repo, head);
    assert.notEqual(refused.status, 0, "the " + kept + " the receipt has names the reviewed bytes, and " + file + " no longer has them");
    assert.match(refused.stderr, new RegExp("RERECORD-CHANGED: .* would change " + kept + " from"));
    assert.deepEqual(fs.readFileSync(receipt), before);
  }
});

test("a receipt whose store copy is missing is recorded again from an unchanged report, not reported done", (t) => {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  const receipt = readReceipt(receiptFile(repo, head));
  const copy = path.join(receiptDir(repo), "reports", receipt.reportSha256 + ".md");
  fs.rmSync(copy);
  assert.match(run(repo, ["verify-report", head]).stderr, /REPORT-COPY: the receipt store has no copy/);
  const result = rerecord(repo, head);
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(result.stdout, /already has report copies/);
  assert.equal(sha256(copy), receipt.reportSha256, "the copy is back, with the reviewed bytes");
  assert.equal(run(repo, ["verify-report", head]).status, 0);
});

// Pre-review attack r5 (attacker 3 F1): "already has report copies" must mean the store holds both copies with the
// reviewed bytes. A copy that is there but changed, and a lane report copy that is gone, are recorded again.
for (const [label, key, spoil, refusal] of [
  ["a review report copy with changed bytes", "reportSha256", (copy) => fs.appendFileSync(copy, "\nVerdict: REQUEST_CHANGES\n"), /REPORT-COPY: the store copy .* no longer has sha256/],
  ["a removed lane report copy", "laneReportSha256", (copy) => fs.rmSync(copy), /REPORT-COPY: the receipt store has no copy of lane report/],
]) {
  test(label + " is put back from the unchanged report, not reported done", (t) => {
    const repo = makeRepo(t);
    git(repo, "branch", "dev/build");
    const base = git(repo, "rev-parse", "HEAD");
    git(repo, "checkout", "-q", "-b", "lane");
    const head = commit(repo, "lane work");
    assert.equal(record(repo, base + ".." + head).status, 0);
    const receipt = readReceipt(receiptFile(repo, head));
    const copy = path.join(receiptDir(repo), "reports", receipt[key] + ".md");
    spoil(copy);
    assert.match(run(repo, ["verify-report", head]).stderr, refusal);
    const result = rerecord(repo, head);
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.stdout, /already has report copies/);
    assert.equal(sha256(copy), receipt[key], "the copy is back, with the reviewed bytes");
    assert.equal(run(repo, ["verify-report", head]).status, 0);
  });
}

test("a re-record keeps a merge-only receipt merge-only", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane work", { "functions/src/lane.js": "module.exports = 1;\n" });
  assert.equal(record(repo, start + ".." + laneHead).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const devHead = commitFiles(repo, "dev/build work", { "functions/src/dev.js": "module.exports = 2;\n" });
  git(repo, "checkout", "-q", "lane");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge dev/build", "dev/build");
  const mergeHead = git(repo, "rev-parse", "HEAD");
  const recorded = record(repo, devHead + ".." + mergeHead, "APPROVE", ["--merge-only"]);
  assert.equal(recorded.status, 0, recorded.stderr);
  const file = receiptFile(repo, mergeHead);
  assert.equal(stripCopies(file).scope, "merge");
  const result = rerecord(repo, mergeHead);
  assert.equal(result.status, 0, result.stderr);
  const again = readReceipt(file);
  assert.equal(again.scope, "merge", "a re-record is no new review, so it cannot widen what the review covered");
  assert.match(again.reportSha256, /^[0-9a-f]{64}$/);

  fs.writeFileSync(file, JSON.stringify({ ...stripCopies(file), scope: "resolution" }, null, 2));
  const unknown = rerecord(repo, mergeHead);
  assert.notEqual(unknown.status, 0);
  assert.match(unknown.stderr, /SCOPE: .* names a scope that is not "merge"/);
});
