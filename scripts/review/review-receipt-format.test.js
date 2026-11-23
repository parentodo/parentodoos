const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, AUTHOR, git, sh, run, makeRepo, commit, commitFiles, record, receiptDir, stampReport, outputOf, scenario, forgeSelf, grandfatheredScripts } = require("./review-receipt.fixture.js");

// record writes "format": "2", and such a receipt gets every rule. A receipt without it, as dev/build's tool wrote them,
// counts only when it is on the grandfathered list (name and sha256), and then keeps the reviewer and report rules and
// the loose greps it was recorded under, so a landing already on dev/build stays valid. Anything else is refused.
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
  const file = path.join(receiptDir(repo), `${head}.json`);
  fs.writeFileSync(file, JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: REVIEWER, author: AUTHOR, recordedBy: "terminal",
    kind: "independent", verdict: "APPROVE", reportPath: path.join(repo, "report.md"), laneReportPath: lane,
    recordedAt: "2026-11-22T10:00:00Z", ...extra,
  }, null, 2));
  return file;
}

test("record writes the receipt format", (t) => {
  const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", `${COUNT}Status: DONE-VERIFIED\n`);
  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
  assert.equal(JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8")).format, "2");
});

// The reviewer's three probes: the old tool's record, a receipt written by hand, and an empty format. Each is refused
// by verify-report and by the merge hook unless the receipt is on the grandfathered list.
test("a receipt without a format is refused unless it is grandfathered", (t) => {
  const copy = grandfatheredScripts(t);
  const { repo, base, head, lane } = landing(t, OLD_REVIEW, OLD_LANE);
  git(repo, "checkout", "-q", "-b", "lane");
  git(repo, "checkout", "-q", "main");
  git(repo, "reset", "-q", "--hard", base);
  const receipt = writeOldReceipt(repo, base, head, lane);
  for (const verify of [run, copy.run]) {
    const refused = verify(repo, ["verify-report", head]);
    assert.notEqual(refused.status, 0, "an unlisted receipt without a format must not count");
    assert.match(refused.stderr, /RECEIPT-FORMAT: .* has no "format" .* at .*\.json:1\. Fix: merge dev\/build into the lane .* record the receipt again/);
  }
  const blocked = copy.merge(repo, "lane");
  assert.notEqual(blocked.status, 0, "the hook must refuse the merge");
  assert.match(outputOf(blocked), /RECEIPT-FORMAT: /);
  git(repo, "merge", "--abort");

  copy.grandfather(receipt);
  const listed = copy.run(repo, ["verify-report", head]);
  assert.equal(listed.status, 0, listed.stderr);
  assert.match(listed.stdout, /carries DONE-VERIFIED: Executed 12 tests/);

  // Listing is by name and digest, so editing a listed receipt takes it off the list.
  writeOldReceipt(repo, base, head, lane, { recordedAt: "2026-11-24T10:00:00Z" });
  const edited = copy.run(repo, ["verify-report", head]);
  assert.notEqual(edited.status, 0, "an edited grandfathered receipt must not count");
  assert.match(edited.stderr, /RECEIPT-FORMAT: .* has no "format"/);
});

test("a receipt with an empty or unknown format is refused even when listed", (t) => {
  const copy = grandfatheredScripts(t);
  const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", `${COUNT}Status: DONE-VERIFIED\n`);
  for (const format of ["", "x", "1", "3"]) {
    copy.grandfather(writeOldReceipt(repo, base, head, lane, { format }));
    const refused = copy.run(repo, ["verify-report", head]);
    assert.notEqual(refused.status, 0, `format "${format}" must be refused`);
    assert.match(refused.stderr, /RECEIPT-FORMAT: .* has a format other than "2", which no record wrote, at .*\.json:1\. Fix: /);
  }
  writeOldReceipt(repo, base, head, lane, { format: "2" });
  assert.equal(copy.run(repo, ["verify-report", head]).status, 0, "the current format passes");
});

test("a receipt with the current format written by hand gets every rule", (t) => {
  const { repo, base, head, lane } = landing(t, OLD_REVIEW, OLD_LANE);
  writeOldReceipt(repo, base, head, lane, { format: "2" });
  const verdict = run(repo, ["verify-report", head]);
  assert.notEqual(verdict.status, 0);
  assert.match(verdict.stderr, /REPORT-VERDICT: .* at .*report\.md:\d+/);
  fs.writeFileSync(path.join(repo, "report.md"), fs.readFileSync(path.join(repo, "report.md"), "utf8").replace("Verdict: REQUEST_CHANGES\n", ""));
  const laneRefused = run(repo, ["verify-report", head]);
  assert.notEqual(laneRefused.status, 0);
  assert.match(laneRefused.stderr, /LANE-STATUS: .* at .*lane\.md:1\. Fix: /);
  assert.notEqual(record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]).status, 0, "record refuses the old lane text");
});

test("a grandfathered receipt still gets the reviewer and report rules", (t) => {
  const copy = grandfatheredScripts(t);
  const { repo, base, head, lane } = landing(t, "Verdict: APPROVE", RESYNC_LANE);
  copy.grandfather(writeOldReceipt(repo, base, head, lane, { reviewer: "independent-reviewer" }));
  const freeText = copy.run(repo, ["verify-report", head]);
  assert.notEqual(freeText.status, 0);
  assert.match(freeText.stderr, /REVIEWER-ID: /);

  copy.grandfather(writeOldReceipt(repo, base, head, lane));
  fs.appendFileSync(path.join(repo, "report.md"), "Unproven: the UI wiring\n");
  const unproven = copy.run(repo, ["verify-report", head]);
  assert.notEqual(unproven.status, 0);
  assert.match(unproven.stderr, /REPORT-UNPROVEN: /);

  fs.writeFileSync(lane, `${COUNT}Status: in progress\n`);
  assert.notEqual(copy.run(repo, ["verify-report", head]).status, 0, "a lane report with no DONE-VERIFIED at all still fails");
});

test("a grandfathered self receipt is listed under its .self name", (t) => {
  const copy = grandfatheredScripts(t);
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  fs.writeFileSync(path.join(repo, "report.md"), `# lane\n\nVerdict: APPROVE\n\n${COUNT}\nUnproven: none\n`);
  forgeSelf(repo, base, head);
  const self = path.join(receiptDir(repo), `${head}.self.json`);
  assert.match(copy.run(repo, ["verify-report", head]).stderr, /RECEIPT-FORMAT: /);
  copy.grandfather(self);
  const listed = copy.run(repo, ["verify-report", head]);
  assert.equal(listed.status, 0, listed.stderr);
});

// The lead's case: a lane merges dev/build, and a landing already on dev/build was receipted by the old tool with a
// lane report the line rules would refuse. Its receipt is on the list, so the lane's own hook lets that merge through.
test("hook: a lane merges dev/build whose landing has a grandfathered receipt", (t) => {
  const copy = grandfatheredScripts(t);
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
  const receipt = writeOldReceipt(repo, base, head, lane);
  git(repo, "checkout", "-q", "dev/build");
  const landed = sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge formal-resync", "formal-resync");
  assert.equal(landed.status, 0, outputOf(landed));

  git(repo, "checkout", "-q", "lane");
  const refused = copy.merge(repo, "dev/build");
  assert.notEqual(refused.status, 0, "an unlisted receipt must not carry the merge");
  assert.match(outputOf(refused), /RECEIPT-FORMAT: /);
  git(repo, "merge", "--abort");

  copy.grandfather(receipt);
  const merged = copy.merge(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
});

// After the word a labelled status line may go on with ". " and a note that neither negates nor conditions it.
const NOTE_ACCEPTED = {
  "the formal-resync line": "Status: DONE-VERIFIED. Head 522cd415.",
  "a Korean label with a note": "상태: DONE-VERIFIED. 헤드 522cd415.",
  "a test count": "Status: DONE-VERIFIED. Executed 234 tests.",
  "a date": "Status: DONE-VERIFIED. 2026-11-23.",
};
// Only those notes count: any other note may negate the word, in any language (the round-3 review's probes).
const FREE_NOTES = [
  "UI 테스트는 실행 안 함.", "미검증 항목 있음.", "UI 제외.", "오류 3건.", "단위 테스트만.", "Nothing pushed.",
  "None of the UI tests ran.", "Cannot run UI tests here.", "Without the UI suite.", "Missing: UI tests.",
  "UI tests outstanding.", "3 tests broken.", "20 errors.", "Crashes on launch.", "Run aborted.", "Revoked — see round 2.",
  "Only unit tests ran.", "213 tests, 28 checks.", "Head 522cd415, 3 failing.", "Executed 0 tests.",
];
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
  ...Object.fromEntries(FREE_NOTES.map((note) => [`a free note "${note}"`, `Status: DONE-VERIFIED. ${note}`])),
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
