const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const { git, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, checkRange, outputOf, landCopiesRule } = require("./review-receipt.fixture.js");

const readReceipt = (repo, head) => JSON.parse(fs.readFileSync(path.join(receiptDir(repo), head + ".json"), "utf8"));
const writeReceipt = (repo, head, receipt) => fs.writeFileSync(path.join(receiptDir(repo), head + ".json"), JSON.stringify(receipt, null, 2));

// Lane A lands docs with a self receipt; lane B, stacked on A and not landed, has an independent receipt from below A.
// verify tries independent receipts first, so B's always covers A's landing first, whatever order the store lists.
function stackedLanes(t, { copiesOnA = false } = {}) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane-a");
  const a = commitFiles(repo, "lane a docs", { "docs/a.md": "# a\n" });
  const self = recordSelf(repo, base + ".." + a);
  assert.equal(self.status, 0, self.stderr);
  git(repo, "checkout", "-q", "-b", "lane-b");
  const b = commit(repo, "lane b work");
  assert.equal(record(repo, base + ".." + b).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane a", "lane-a");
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
  assert.match(missing.stderr, /REPORT-COPY: .* has no reportSha256/);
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

// Lanes a <- b <- c are stacked docs lanes; only a lands on dev/build, through a merge the hook did not see.
function landedUnderOthers(t, { a, b, bCopyless = false, cSelf = false }) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane-a");
  const aHead = commitFiles(repo, "lane a docs", { "docs/a.md": "# a\n" });
  if (a === "reject") assert.equal(record(repo, base + ".." + aHead, "REQUEST_CHANGES").status, 0);
  if (a === "self") assert.equal(recordSelf(repo, base + ".." + aHead).status, 0);
  if (a === "independent") assert.equal(record(repo, base + ".." + aHead).status, 0);
  git(repo, "checkout", "-q", "-b", "lane-b");
  const bHead = commitFiles(repo, "lane b docs", { "docs/b.md": "# b\n" });
  if (b) assert.equal(record(repo, base + ".." + bHead).status, 0);
  git(repo, "checkout", "-q", "-b", "lane-c");
  const cHead = commitFiles(repo, "lane c docs", { "docs/c.md": "# c\n" });
  if (cSelf) assert.equal(recordSelf(repo, base + ".." + cHead).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane a", "lane-a");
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
