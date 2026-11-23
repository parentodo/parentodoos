const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { REVIEWER, AUTHOR, gitEnv, git, run, commitFiles, receiptDir, checkRange, outputOf, integrationRepo, hooksPath } = require("./review-receipt.fixture.js");

// check-review-receipts.sh is the gate for every landing that pre-merge-commit does not see: a fast-forward merge
// (post-merge), a merge made with --no-verify, and a push. It judges the covering receipt with the rules verify-report
// applies in pre-merge-commit (receipt_evidence_rule): the receipt's format, the review verdict and the lane status.

const DONE_LANE = "# Lane\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n";
const OPEN_LANE = "# Lane\n\nExecuted 12 tests\n\nStatus: NOT DONE-VERIFIED — 20 failures\n";
const review = (head, verdict) => `# Review\n\nReviewed head: ${head}\nReviewer: ${REVIEWER}\n\nUnproven: none\n\nVerdict: ${verdict}\n`;

// dev/build at base, and a lane one code commit ahead of it (two when twoCommits), with its review and lane reports.
function landing(t, { reviewVerdict = "APPROVE", lane = DONE_LANE, twoCommits = false } = {}) {
  const repo = integrationRepo(t, "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  if (twoCommits) commitFiles(repo, "feat(x): first", { "functions/src/b.js": "module.exports = 2;\n" });
  const head = commitFiles(repo, "feat(x): a", { "functions/src/a.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "dev/build");
  fs.writeFileSync(path.join(repo, "report.md"), review(head, reviewVerdict));
  fs.writeFileSync(path.join(repo, "lane.md"), lane);
  return { repo, base, head };
}

// A receipt written by hand, the way an old copy of the tool or a person could: it says APPROVE whatever the reports say.
function handReceipt(repo, base, head, format) {
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  const file = path.join(receiptDir(repo), `${head}.json`);
  const fields = {
    ...(format === undefined ? {} : { format }),
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: REVIEWER, author: AUTHOR, kind: "independent",
    verdict: "APPROVE", reportPath: path.join(repo, "report.md"), laneReportPath: path.join(repo, "lane.md"),
    recordedAt: "2026-11-23T00:00:00Z",
  };
  fs.writeFileSync(file, `${JSON.stringify(fields, null, 2)}\n`);
  return file;
}

function recordLane(repo, base, head) {
  const recorded = run(repo, ["record", "--range", `${base}..${head}`, "--reviewer", REVIEWER, "--author", AUTHOR, "--verdict", "APPROVE",
    "--report", path.join(repo, "report.md"), "--evidence", path.join(repo, "lane.md"), "--allow-non-head"]);
  assert.equal(recorded.status, 0, outputOf(recorded));
}

const fastForward = (repo) => {
  git(repo, "config", "core.hooksPath", hooksPath);
  return spawnSync("git", ["merge", "lane"], { cwd: repo, encoding: "utf8", env: gitEnv() });
};

const HAND_MADE = [
  { name: "a hand-made receipt with no format", format: undefined, options: { reviewVerdict: "REQUEST_CHANGES — I would approve after B1", lane: OPEN_LANE }, code: /RECEIPT-FORMAT: .* has no "format"/ },
  { name: "a format \"2\" receipt whose lane report is NOT DONE-VERIFIED", format: "2", options: { lane: OPEN_LANE }, code: /LANE-STATUS: a status line in the lane report's last round is not DONE-VERIFIED/ },
  { name: "a format \"2\" receipt whose review says REQUEST_CHANGES", format: "2", options: { reviewVerdict: "REQUEST_CHANGES — I would approve after B1" }, code: /REPORT-VERDICT: the receipt says APPROVE but a verdict line/ },
];

for (const { name, format, options, code } of HAND_MADE) {
  test(`a fast-forward on dev/build with ${name} is named by post-merge and refused by the checker`, (t) => {
    const { repo, base, head } = landing(t, options);
    handReceipt(repo, base, head, format);
    const merged = fastForward(repo);
    assert.equal(git(repo, "rev-parse", "HEAD"), head, "git ignores post-merge's exit code, so the fast-forward is in place");
    assert.match(outputOf(merged), /LANDING-RECEIPT: the merge or pull that just ended/);
    assert.match(outputOf(merged), code);
    const checked = checkRange(repo, `${base}..HEAD`);
    assert.equal(checked.status, 1, outputOf(checked));
    assert.match(outputOf(checked), code);
  });

  test(`a --no-ff --no-verify merge with ${name} is refused by the checker`, (t) => {
    const { repo, base, head } = landing(t, options);
    handReceipt(repo, base, head, format);
    git(repo, "-c", `core.hooksPath=${hooksPath}`, "merge", "--no-ff", "--no-verify", "-q", "-m", "merge lane", "lane");
    const checked = checkRange(repo, `${base}..HEAD`);
    assert.equal(checked.status, 1, outputOf(checked));
    assert.match(outputOf(checked), code);
    assert.match(outputOf(checked), /1 of 1 landings have no covering APPROVE receipt whose reports pass/);
  });
}

test("a recorded receipt lands a two-commit lane by fast-forward and by merge commit", (t) => {
  const { repo, base, head } = landing(t, { twoCommits: true });
  recordLane(repo, base, head);
  const merged = fastForward(repo);
  assert.equal(merged.status, 0, outputOf(merged));
  assert.doesNotMatch(outputOf(merged), /LANDING-RECEIPT/);
  const checked = checkRange(repo, `${base}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
  assert.match(checked.stdout, /all 2 landings/);

  git(repo, "reset", "-q", "--hard", base);
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-ff", "-q", "-m", "merge lane", "lane");
  const viaMerge = checkRange(repo, `${base}..HEAD`);
  assert.equal(viaMerge.status, 0, outputOf(viaMerge));
});

test("the checker refuses a recorded receipt whose review report was deleted, as verify-report does", (t) => {
  const { repo, base, head } = landing(t);
  recordLane(repo, base, head);
  fs.rmSync(path.join(repo, "report.md"));
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "lane");
  const checked = checkRange(repo, `${base}..HEAD`);
  assert.equal(checked.status, 1, outputOf(checked));
  assert.match(outputOf(checked), /report\.md but that file does not exist; the review evidence is gone/);
  assert.match(run(repo, ["verify-report", head]).stderr, /report\.md but that file does not exist/);
});

test("the checker lands a grandfathered receipt with no format on its loose tier, and only that file", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-review-scripts-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const root = path.join(dir, "scripts");
  fs.cpSync(path.join(__dirname, ".."), root, { recursive: true, filter: (src) => path.basename(src) !== "node_modules" });
  const list = path.join(root, "review", "grandfathered-receipts.txt");
  const checker = path.join(root, "review", "check-review-receipts.sh");
  const { repo, base, head } = landing(t);
  const receipt = handReceipt(repo, base, head, undefined);
  fs.writeFileSync(list, `${head} ${crypto.createHash("sha256").update(fs.readFileSync(receipt)).digest("hex")}\n`);
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "lane");
  const check = () => spawnSync("bash", [checker, `${base}..HEAD`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  const listed = check();
  assert.equal(listed.status, 0, outputOf(listed));
  fs.appendFileSync(receipt, " ");
  const edited = check();
  assert.equal(edited.status, 1, outputOf(edited));
  assert.match(outputOf(edited), /RECEIPT-FORMAT: .* has no "format" and is not one of the receipts recorded before the line rules/);
});
