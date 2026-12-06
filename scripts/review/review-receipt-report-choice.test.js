const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");

const { hooksPath, scriptPath, checkerPath, gitEnv, git, sh, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, checkRange, outputOf, landCopiesRule } = require("./review-receipt.fixture.js");

const checkEveryLanding = (repo, range) => spawnSync("bash", [checkerPath, "--explain", range], { cwd: repo, encoding: "utf8", env: gitEnv() });

const readReceipt = (repo, head) => JSON.parse(fs.readFileSync(path.join(receiptDir(repo), head + ".json"), "utf8"));
const writeReceipt = (repo, head, receipt) => fs.writeFileSync(path.join(receiptDir(repo), head + ".json"), JSON.stringify(receipt, null, 2));

function stackedLanes(t, { copiesOnA = false } = {}) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane-a");
  const a = commitFiles(repo, "lane a docs", { "docs/a.md": "# a\n" });
  const self = recordSelf(repo, base + ".." + a);
  assert.equal(self.status, 0, self.stderr);
  git(repo, "checkout", "-q", "-b", "fix/lane-b");
  const b = commit(repo, "lane b work");
  assert.equal(record(repo, base + ".." + b).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane a", "fix/lane-a");
  const landing = git(repo, "rev-parse", "HEAD");
  landCopiesRule(repo);
  const { reportSha256, laneReportSha256, ...copylessB } = readReceipt(repo, b);
  writeReceipt(repo, b, copylessB);
  const selfFile = path.join(receiptDir(repo), a + ".self.json");
  const selfReceipt = JSON.parse(fs.readFileSync(selfFile, "utf8"));
  if (!copiesOnA) {
    const { reportSha256: dropped, ...copylessA } = selfReceipt;
    fs.writeFileSync(selfFile, JSON.stringify(copylessA, null, 2));
  }
  return { repo, base, a, b, landing, selfFile, selfCopy: path.join(receiptDir(repo), "reports", selfReceipt.reportSha256 + ".md") };
}

test("verify --report and check-review-receipts take the landed lane's own receipt when another lane's covering receipt fails the report rules", (t) => {
  const { repo, base, a, b, landing, selfFile } = stackedLanes(t);
  const hook = run(repo, ["verify-report", landing]);
  assert.equal(hook.status, 0, hook.stderr);
  const verified = run(repo, ["verify", "--report", "--base", base, landing]);
  assert.equal(verified.status, 0, "a receipt that passes every rule covers the landing: " + verified.stderr);
  const checked = checkRange(repo, base + ".." + landing);
  assert.equal(checked.status, 0, outputOf(checked));
  assert.match(checked.stdout, /all 1 landings in .* are covered/);

  const ownFile = path.join(receiptDir(repo), a + ".json");
  writeReceipt(repo, a, { ...readReceipt(repo, b), headSha: a, range: base + ".." + a, reportSha256: "0".repeat(64) });
  for (const args of [["verify", "--report", "--base", base, landing], ["verify-report", landing]]) {
    const own = run(repo, args);
    assert.notEqual(own.status, 0, args[0] + ": a failing receipt of the landed lane refuses, though its self receipt passes");
    assert.match(own.stderr, /REPORT-COPY: the receipt store has no copy/);
  }
  fs.rmSync(ownFile);

  fs.rmSync(selfFile);
  const missing = run(repo, ["verify", "--report", "--base", base, landing]);
  assert.notEqual(missing.status, 0, "only lane B's copyless receipt is left");
  assert.match(missing.stderr, /no APPROVE receipt names/);
  assert.notEqual(checkRange(repo, base + ".." + landing).status, 0);
});

test("verify --report and check-review-receipts refuse the landing when the landed lane's own report copy changed", (t) => {
  const { repo, base, landing, selfCopy } = stackedLanes(t, { copiesOnA: true });
  assert.equal(run(repo, ["verify", "--report", "--base", base, landing]).status, 0);
  fs.appendFileSync(selfCopy, "\nVerdict: REQUEST_CHANGES\n");
  const verified = run(repo, ["verify", "--report", "--base", base, landing]);
  assert.notEqual(verified.status, 0, "no receipt passes the report rules");
  assert.match(verified.stderr, /REPORT-COPY: the store copy .* no longer has sha256/, "the refusal names the landed lane's own receipt");
  const checked = checkRange(repo, base + ".." + landing);
  assert.notEqual(checked.status, 0);
  assert.match(outputOf(checked), /REPORT-COPY: the store copy .* no longer has sha256/);
});

function landedUnderOthers(t, { a, b, bCopyless = false, cSelf = false }) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane-a");
  const aHead = commitFiles(repo, "lane a docs", { "docs/a.md": "# a\n" });
  if (a === "reject") assert.equal(record(repo, base + ".." + aHead, "REQUEST_CHANGES").status, 0);
  if (a === "self") assert.equal(recordSelf(repo, base + ".." + aHead).status, 0);
  if (a === "independent") assert.equal(record(repo, base + ".." + aHead).status, 0);
  git(repo, "checkout", "-q", "-b", "fix/lane-b");
  const bHead = commitFiles(repo, "lane b docs", { "docs/b.md": "# b\n" });
  if (b) assert.equal(record(repo, base + ".." + bHead).status, 0);
  git(repo, "checkout", "-q", "-b", "fix/lane-c");
  const cHead = commitFiles(repo, "lane c docs", { "docs/c.md": "# c\n" });
  if (cSelf) assert.equal(recordSelf(repo, base + ".." + cHead).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane a", "fix/lane-a");
  const landing = git(repo, "rev-parse", "HEAD");
  if (bCopyless) {
    landCopiesRule(repo);
    const { reportSha256, laneReportSha256, ...copyless } = readReceipt(repo, bHead);
    writeReceipt(repo, bHead, copyless);
  }
  return { repo, base, a: aHead, b: bHead, landing };
}

function assertRangeModeRefuses({ repo, base, landing }, reason) {
  const hook = run(repo, ["verify-report", landing]);
  assert.notEqual(hook.status, 0, "the hook's check refuses the landing");
  assert.match(hook.stderr, reason);
  const verified = run(repo, ["verify", "--report", "--base", base, landing]);
  assert.notEqual(verified.status, 0, "verify --report passed a landing that verify-report refuses: " + outputOf(verified));
  assert.match(verified.stderr, reason);
  const checked = checkRange(repo, base + ".." + landing);
  assert.notEqual(checked.status, 0, "check-review-receipts passed a landing that verify-report refuses: " + outputOf(checked));
  assert.match(outputOf(checked), reason);
}

const editCopy = (repo, receiptFile) =>
  fs.appendFileSync(path.join(receiptDir(repo), "reports", JSON.parse(fs.readFileSync(receiptFile, "utf8")).reportSha256 + ".md"), "\nedited after review\n");

test("check-review-receipts refuses a landing whose lane head has an independent REQUEST_CHANGES, though another lane's valid receipt covers it", (t) => {
  const { repo, base, landing } = landedUnderOthers(t, { a: "reject", b: true });
  const checked = checkRange(repo, base + ".." + landing);
  assert.notEqual(checked.status, 0, "a rejected lane head landed and the range check passed: " + outputOf(checked));
  assert.match(outputOf(checked), /no APPROVE receipt names/);
  const hook = run(repo, ["verify-report", landing]);
  assert.notEqual(hook.status, 0);
  assert.match(hook.stderr, /no APPROVE receipt names/);
});

test("verify --report refuses a rejected lane head when another lane's covering receipt fails the report rules and a third lane's self receipt passes them", (t) => {
  assertRangeModeRefuses(landedUnderOthers(t, { a: "reject", b: true, bCopyless: true, cSelf: true }), /no APPROVE receipt names/);
});

test("verify --report refuses a landing whose own self receipt has an edited report copy, though another lane's valid receipt covers it", (t) => {
  const lanes = landedUnderOthers(t, { a: "self", b: true });
  editCopy(lanes.repo, path.join(receiptDir(lanes.repo), lanes.a + ".self.json"));
  assertRangeModeRefuses(lanes, /REPORT-COPY: the store copy .* no longer has sha256/);
});

test("verify --report refuses a landing whose own independent receipt has an edited report copy, though another lane's valid independent receipt covers it", (t) => {
  const lanes = landedUnderOthers(t, { a: "independent", b: true });
  editCopy(lanes.repo, path.join(receiptDir(lanes.repo), lanes.a + ".json"));
  assertRangeModeRefuses(lanes, /REPORT-COPY: the store copy .* no longer has sha256/);
});

function landingWithReplacedRejection(t, replace) {
  const lanes = landedUnderOthers(t, { a: "reject", b: true });
  const rejection = path.join(receiptDir(lanes.repo), lanes.a + ".json");
  replace(rejection);
  return lanes;
}

test("verify --report and check-review-receipts refuse a landing whose rejected lane head lost its receipt file", (t) => {
  assertRangeModeRefuses(landingWithReplacedRejection(t, (rejection) => fs.rmSync(rejection)), /no APPROVE receipt names/);
});

test("verify --report and check-review-receipts refuse a landing whose rejected lane head has a directory in place of its receipt", (t) => {
  assertRangeModeRefuses(landingWithReplacedRejection(t, (rejection) => { fs.rmSync(rejection); fs.mkdirSync(rejection); }), /no APPROVE receipt names/);
});

test("verify --report and check-review-receipts refuse a landing whose rejected lane head has a dangling link in place of its receipt", (t) => {
  const lanes = landingWithReplacedRejection(t, (rejection) => { fs.rmSync(rejection); fs.symlinkSync(path.join(path.dirname(rejection), "nowhere.json"), rejection); });
  assertRangeModeRefuses(lanes, /no APPROVE receipt names/);
});

test("verify --report and check-review-receipts refuse a landing whose rejected lane head has an unreadable receipt", (t) => {
  const lanes = landingWithReplacedRejection(t, (rejection) => fs.chmodSync(rejection, 0));
  assertRangeModeRefuses(lanes, /no APPROVE receipt names/);
});

function laneWithOctopus(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  const heads = {};
  for (const lane of ["a", "z", "c"]) {
    git(repo, "checkout", "-q", "-b", "fix/lane-" + lane, "dev/build");
    heads[lane] = commitFiles(repo, "lane " + lane + " docs", { ["docs/" + lane + ".md"]: "# " + lane + "\n" });
    if (lane !== "c") assert.equal(record(repo, base + ".." + heads[lane]).status, 0);
  }
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lanes a and z", "fix/lane-a", "fix/lane-z");
  const octopus = git(repo, "rev-parse", "HEAD");
  assert.equal(git(repo, "rev-list", "--parents", "-n", "1", octopus).split(" ").length, 4, "three parents");
  const head = commitFiles(repo, "lane c more docs", { "docs/c2.md": "# c2\n" });
  assert.equal(record(repo, base + ".." + head).status, 0);
  return { repo, base, first: heads.c, octopus, head };
}

test("check-review-receipts and verify --report refuse a merge of more than two parents inside a fast-forwarded lane", (t) => {
  const { repo, base, first, octopus, head } = laneWithOctopus(t);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "fix/lane-c");
  const verified = run(repo, ["verify", "--report", "--base", first, octopus]);
  assert.notEqual(verified.status, 0, "verify --report passed an octopus merge: " + outputOf(verified));
  assert.match(verified.stderr, /OCTOPUS: commit [0-9a-f]{40} has more than two parents.* Fix: /);
  const checked = checkRange(repo, base + ".." + head);
  assert.notEqual(checked.status, 0, "check-review-receipts passed a range with an octopus merge: " + outputOf(checked));
  assert.match(outputOf(checked), /OCTOPUS: /);
});

test("check-review-receipts refuses a lane landed with a two-parent merge when the lane holds a merge of more than two parents", (t) => {
  const { repo, base, octopus } = laneWithOctopus(t);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane c", "fix/lane-c");
  const landing = git(repo, "rev-parse", "HEAD");
  const checked = checkRange(repo, base + ".." + landing);
  assert.notEqual(checked.status, 0, "check-review-receipts passed a lane that holds an octopus merge: " + outputOf(checked));
  assert.ok(outputOf(checked).includes("OCTOPUS: commit " + octopus), outputOf(checked));
});

test("the pre-merge-commit hook refuses a lane that holds a merge of more than two parents", (t) => {
  const { repo, octopus } = laneWithOctopus(t);
  git(repo, "checkout", "-q", "-b", "fix/lane-d", "dev/build");
  commitFiles(repo, "lane d docs", { "docs/d.md": "# d\n" });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane c", "fix/lane-c");
  assert.notEqual(merged.status, 0, "the hook passed a lane that holds an octopus merge: " + outputOf(merged));
  assert.ok(outputOf(merged).includes("OCTOPUS: commit " + octopus), outputOf(merged));
  assert.equal(git(repo, "rev-parse", "HEAD"), before, "no merge commit was made");
});

function twoReceiptedLanes(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  for (const lane of ["a", "z"]) {
    git(repo, "checkout", "-q", "-b", "fix/lane-" + lane, "dev/build");
    assert.equal(record(repo, base + ".." + commitFiles(repo, "lane " + lane + " docs", { ["docs/" + lane + ".md"]: "# " + lane + "\n" })).status, 0);
  }
  git(repo, "checkout", "-q", "-b", "fix/lane-c", "dev/build");
  commitFiles(repo, "lane c docs", { "docs/c.md": "# c\n" });
  git(repo, "config", "core.hooksPath", hooksPath);
  return repo;
}

test("the pre-merge-commit hook refuses a merge of two receipted lanes at once", (t) => {
  const repo = twoReceiptedLanes(t);
  const before = git(repo, "rev-parse", "HEAD");
  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lanes a and z", "fix/lane-a", "fix/lane-z");
  assert.notEqual(merged.status, 0, "the hook passed an octopus merge: " + outputOf(merged));
  assert.match(outputOf(merged), /OCTOPUS: the merge in progress has more than two parents.* Fix: /);
  assert.equal(git(repo, "rev-parse", "HEAD"), before, "no merge commit was made");
});

test("a git commit that ends a merge of two receipted lanes left in progress is refused", (t) => {
  const repo = twoReceiptedLanes(t);
  const before = git(repo, "rev-parse", "HEAD");
  const staged = sh(repo, "merge", "--no-ff", "--no-commit", "fix/lane-a", "fix/lane-z");
  assert.equal(staged.status, 0, outputOf(staged));
  const committed = sh(repo, "commit", "-m", "merge lanes a and z");
  assert.notEqual(committed.status, 0, "the hook passed a commit that ends an octopus merge: " + outputOf(committed));
  assert.match(outputOf(committed), /OCTOPUS: the merge in progress has more than two parents/);
  assert.equal(git(repo, "rev-parse", "HEAD"), before, "no merge commit was made");
});

function mergeHeadWithoutFinalNewline(repo) {
  const file = path.join(repo, git(repo, "rev-parse", "--git-path", "MERGE_HEAD"));
  const heads = fs.readFileSync(file, "utf8");
  assert.ok(heads.endsWith("\n"), JSON.stringify(heads));
  fs.writeFileSync(file, heads.replace(/\n$/, ""));
  return fs.readFileSync(file, "utf8").split("\n");
}

test("a git commit that ends a merge of two receipted lanes is refused when MERGE_HEAD has no final newline", (t) => {
  const repo = twoReceiptedLanes(t);
  const before = git(repo, "rev-parse", "HEAD");
  const staged = sh(repo, "merge", "--no-ff", "--no-commit", "fix/lane-a", "fix/lane-z");
  assert.equal(staged.status, 0, outputOf(staged));
  assert.deepEqual(mergeHeadWithoutFinalNewline(repo), [git(repo, "rev-parse", "fix/lane-a"), git(repo, "rev-parse", "fix/lane-z")]);
  const committed = sh(repo, "commit", "-m", "merge lanes a and z");
  assert.notEqual(committed.status, 0, "the hook passed a commit that ends an octopus merge: " + outputOf(committed));
  assert.match(outputOf(committed), /OCTOPUS: the merge in progress has more than two parents/);
  assert.equal(git(repo, "rev-parse", "HEAD"), before, "no merge commit was made");
});

test("a git commit that ends a merge of one receipted lane passes when MERGE_HEAD has no final newline", (t) => {
  const repo = twoReceiptedLanes(t);
  const before = git(repo, "rev-parse", "HEAD");
  const staged = sh(repo, "merge", "--no-ff", "--no-commit", "fix/lane-a");
  assert.equal(staged.status, 0, outputOf(staged));
  assert.deepEqual(mergeHeadWithoutFinalNewline(repo), [git(repo, "rev-parse", "fix/lane-a")]);
  const committed = sh(repo, "commit", "-m", "merge lane a");
  assert.equal(committed.status, 0, outputOf(committed));
  assert.equal(git(repo, "rev-list", "--parents", "-n", "1", "HEAD"), [git(repo, "rev-parse", "HEAD"), before, git(repo, "rev-parse", "fix/lane-a")].join(" "));
});

test("verify-merge and verify-report with no merge in progress say so under /bin/bash", (t) => {
  const repo = makeRepo(t);
  const env = Object.fromEntries(Object.entries(gitEnv()).filter(([key]) => !key.startsWith("GITHEAD_")));
  const merge = spawnSync("/bin/bash", [scriptPath, "verify-merge"], { cwd: repo, encoding: "utf8", env });
  assert.equal(merge.status, 1, merge.stderr);
  assert.match(merge.stderr, /no merge in progress: MERGE_HEAD and GITHEAD_\* are missing/);
  const report = spawnSync("/bin/bash", [scriptPath, "verify-report"], { cwd: repo, encoding: "utf8", env });
  assert.equal(report.status, 1, report.stderr);
  assert.match(report.stderr, /verify-report: pass a commit, or run it during a merge/);
});

function laneThatMergedDevBuild(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane-c");
  commitFiles(repo, "lane c code", { "functions/src/c.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "dev/build");
  const tip = commitFiles(repo, "direct docs commit", { "docs/d.md": "# d\n" });
  git(repo, "checkout", "-q", "fix/lane-c");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge dev/build into lane c", "dev/build");
  const head = commitFiles(repo, "lane c docs", { "docs/c2.md": "# c2\n" });
  assert.equal(record(repo, base + ".." + head).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  return { repo, tip, head };
}

test("check-review-receipts refuses a lane that merged dev/build into itself and is then fast-forwarded onto dev/build", (t) => {
  const { repo, tip, head } = laneThatMergedDevBuild(t);
  git(repo, "merge", "-q", "--ff-only", "fix/lane-c");
  const checked = checkRange(repo, tip + ".." + head);
  assert.notEqual(checked.status, 0, outputOf(checked));
  // The ff'd-onto lane's merge folds dev/build in and must not be covered by an ancestor-based receipt: the tool refuses
  // it because its base is not the merged-in base (or as no receipt naming it). Either refusal closes the same fail-open.
  assert.match(outputOf(checked), /(the lane merged .* covered only by a receipt whose base is|wrong base .*is not on the reviewed line|no APPROVE receipt names )/);
});

test("check-review-receipts passes a lane that merged dev/build into itself and is landed with a --no-ff merge", (t) => {
  const { repo, tip } = laneThatMergedDevBuild(t);
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane c", "fix/lane-c");
  const checked = checkRange(repo, tip + ".." + git(repo, "rev-parse", "HEAD"));
  assert.equal(checked.status, 0, outputOf(checked));
  assert.match(checked.stdout, /all 1 landings in .* are covered/);
});

function laneWithOldRejection(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane-a");
  const rejected = commitFiles(repo, "lane a code", { "functions/src/a.js": "module.exports = 1;\n" });
  assert.equal(record(repo, base + ".." + rejected, "REQUEST_CHANGES").status, 0);
  const head = commitFiles(repo, "lane a fix", { "functions/src/a.js": "module.exports = 2;\n" });
  assert.equal(record(repo, base + ".." + head).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  return { repo, base, rejected, head };
}

test("check-review-receipts refuses a fast-forwarded lane whose middle commit has an independent REQUEST_CHANGES", (t) => {
  const { repo, base, rejected, head } = laneWithOldRejection(t);
  git(repo, "merge", "-q", "--ff-only", "fix/lane-a");
  const verified = run(repo, ["verify", "--report", "--base", base, rejected]);
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.ok(verified.stderr.includes("no APPROVE receipt names " + rejected), verified.stderr);
  const checked = checkEveryLanding(repo, base + ".." + head);
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), /1 of 2 landings have no covering APPROVE receipt/);
});

test("check-review-receipts passes a lane whose middle commit has an independent REQUEST_CHANGES when it is landed with a --no-ff merge", (t) => {
  const { repo, base } = laneWithOldRejection(t);
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane a", "fix/lane-a");
  const checked = checkRange(repo, base + ".." + git(repo, "rev-parse", "HEAD"));
  assert.equal(checked.status, 0, outputOf(checked));
});
