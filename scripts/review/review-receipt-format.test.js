const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, AUTHOR, git, sh, run, makeRepo, commit, commitFiles, record, receiptDir, stampReport, mergeThroughHook, outputOf } = require("./review-receipt.fixture.js");

// A receipt verifies under the rules of the tool that recorded it. record writes "format": "2", and only such a receipt
// gets the verdict line and lane status line rules. A receipt without it, as dev/build's tool wrote them, keeps the
// reviewer and report rules and the loose greps it was recorded under, so a landing already on dev/build stays valid.
const COUNT = "Executed 12 tests (12 node tests passed)\n";

// The formal-resync lane's real status line, which the lead's merge of dev/build was refused on.
const RESYNC_LANE = `${COUNT}\nStatus: DONE-VERIFIED. Head 522cd415.\n`;
// Lane and review text the old tool accepted and the line rules refuse under any reading of the trailing note.
const OLD_LANE = `> 상태: 1차 종료 기록(역사), 결과는 DONE-VERIFIED\n\n${COUNT}`;
const OLD_REVIEW = "Verdict: REQUEST_CHANGES\n\n## Round 2\n\nVerdict: APPROVE";

function landing(t, review, lane) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  fs.writeFileSync(path.join(repo, "report.md"), `# review\n\n${review}\n\nUnproven: none\n`);
  stampReport(repo, head);
  const lanePath = path.join(repo, "lane.md");
  fs.writeFileSync(lanePath, lane);
  return { repo, base, head, lane: lanePath };
}

// The fields dev/build's record writes, with no format.
function writeOldReceipt(repo, base, head, lane, extra = {}) {
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: REVIEWER, author: AUTHOR, recordedBy: "terminal",
    kind: "independent", verdict: "APPROVE", reportPath: path.join(repo, "report.md"), laneReportPath: lane,
    recordedAt: "2026-11-22T10:00:00Z", ...extra,
  }, null, 2));
}

test("record writes the receipt format", (t) => {
  const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", `${COUNT}Status: DONE-VERIFIED\n`);
  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
  assert.equal(JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8")).format, "2");
});

test("verify-report keeps the old lane and verdict checks for a receipt without a format", (t) => {
  const { repo, base, head, lane } = landing(t, OLD_REVIEW, OLD_LANE);
  writeOldReceipt(repo, base, head, lane);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
  assert.match(reported.stdout, /carries DONE-VERIFIED: Executed 12 tests/);

  // The same files under a receipt that has a format are refused, so the field is what decides.
  for (const format of ["2", "x"]) {
    writeOldReceipt(repo, base, head, lane, { format });
    const strict = run(repo, ["verify-report", head]);
    assert.notEqual(strict.status, 0, `format ${format} must get the line rules`);
    assert.match(strict.stderr, /REPORT-VERDICT: .* at .*report\.md:\d+/);
  }
  fs.writeFileSync(path.join(repo, "report.md"), fs.readFileSync(path.join(repo, "report.md"), "utf8").replace("Verdict: REQUEST_CHANGES\n", ""));
  const laneRefused = run(repo, ["verify-report", head]);
  assert.notEqual(laneRefused.status, 0);
  assert.match(laneRefused.stderr, /LANE-STATUS: .* at .*lane\.md:1\. Fix: /);
  assert.notEqual(record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]).status, 0, "record refuses the old lane text");
});

test("verify-report still applies the reviewer and report rules to a receipt without a format", (t) => {
  const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", RESYNC_LANE);
  writeOldReceipt(repo, base, head, lane, { reviewer: "independent-reviewer" });
  const freeText = run(repo, ["verify-report", head]);
  assert.notEqual(freeText.status, 0);
  assert.match(freeText.stderr, /REVIEWER-ID: /);

  writeOldReceipt(repo, base, head, lane);
  fs.appendFileSync(path.join(repo, "report.md"), "Unproven: the UI wiring\n");
  const unproven = run(repo, ["verify-report", head]);
  assert.notEqual(unproven.status, 0);
  assert.match(unproven.stderr, /REPORT-UNPROVEN: /);

  fs.writeFileSync(lane, `${COUNT}Status: in progress\n`);
  writeOldReceipt(repo, base, head, lane);
  assert.notEqual(run(repo, ["verify-report", head]).status, 0, "a lane report with no DONE-VERIFIED at all still fails");
});

// The lead's case: a lane merges dev/build, and a landing already on dev/build was receipted by the old tool with a
// lane report the line rules would refuse. The lane's own hook has to let that merge through.
test("hook: a lane merges dev/build whose landing has a receipt without a format", (t) => {
  const repo = makeRepo(t);
  git(repo, "branch", "-M", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  commitFiles(repo, "lane work", { "docs/lane.md": "# lane\n" });
  git(repo, "checkout", "-q", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "formal-resync");
  const head = commitFiles(repo, "resync", { "functions/src/a.js": "module.exports = 1;\n" });
  fs.writeFileSync(path.join(repo, "report.md"), `# review\n\n${OLD_REVIEW}\n\nUnproven: none\n`);
  stampReport(repo, head);
  const lane = path.join(repo, "lane.md");
  fs.writeFileSync(lane, `${OLD_LANE}${RESYNC_LANE}`);
  writeOldReceipt(repo, base, head, lane);
  git(repo, "checkout", "-q", "dev/build");
  const landed = sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge formal-resync", "formal-resync");
  assert.equal(landed.status, 0, outputOf(landed));

  git(repo, "checkout", "-q", "lane");
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
});

// After the word a labelled status line may go on with ". " and a note that neither negates nor conditions it.
const NOTE_ACCEPTED = {
  "the formal-resync line": "Status: DONE-VERIFIED. Head 522cd415.",
  "a note with a count": "Status: DONE-VERIFIED. 213 tests, 28 checks.",
  "a Korean label with a note": "상태: DONE-VERIFIED. 헤드 522cd415.",
};
const NOTE_REFUSED = {
  "an exception": "Status: DONE-VERIFIED. Except 3 failing.",
  "a negation": "Status: DONE-VERIFIED. Not pushed.",
  "a contraction": "Status: DONE-VERIFIED. Tests didn't run.",
  "a condition": "Status: DONE-VERIFIED. Pending the B1 fix.",
  "a Korean negation": "상태: DONE-VERIFIED. 아직 아님.",
  "a question mark": "Status: DONE-VERIFIED?",
  "a negated word with a note": "Status: NOT DONE-VERIFIED. Head 522cd415.",
  "a note without the period": "Status: DONE-VERIFIED Head 522cd415",
  "a bare line with a note": "DONE-VERIFIED. Head 522cd415.",
};

// A report appends a round at a time, so the last labelled status line is the lane's status.
const ROUNDS_ACCEPTED = {
  "a blocked round followed by a done round": "## Round 1\n\nStatus: BLOCKED — the gate is red\n\n## Round 2\n\nStatus: DONE-VERIFIED\n",
  "an indented negation in an earlier round": "## Round 1\n\n    Status: NOT DONE-VERIFIED\n\n## Round 2\n\nStatus: DONE-VERIFIED\n",
};
const ROUNDS_REFUSED = {
  "a done round followed by a blocked round": "## Round 1\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nStatus: BLOCKED — the gate is red\n",
  "a bare token after a blocked status": "Status: BLOCKED\n\n## DONE-VERIFIED\n",
  "an indented negation after the done line": "Status: DONE-VERIFIED\n\n    Status: NOT DONE-VERIFIED\n",
};

for (const [name, text] of Object.entries({ ...NOTE_ACCEPTED, ...ROUNDS_ACCEPTED })) {
  test(`record and verify-report accept a lane report: ${name}`, (t) => {
    const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", `${COUNT}\n${text}\n`);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.equal(recorded.status, 0, recorded.stderr);
    const reported = run(repo, ["verify-report", head]);
    assert.equal(reported.status, 0, reported.stderr);
  });
}

for (const [name, text] of Object.entries({ ...NOTE_REFUSED, ...ROUNDS_REFUSED })) {
  test(`record refuses a lane report: ${name}`, (t) => {
    const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", `${COUNT}\n${text}\n`);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.notEqual(recorded.status, 0, "record must refuse the lane report");
    assert.match(recorded.stderr, /LANE-STATUS: .* at .*lane\.md:\d+\. Fix: /);
  });
}
