const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, git, run, makeRepo, commit, commitFiles, record, receiptDir, stampReport, grandfatheredScripts } = require("./review-receipt.fixture.js");

// A lane report proves its tests ran with a status line that reads DONE-VERIFIED and nothing else. A line that only
// contains the word, such as "Status: NOT DONE-VERIFIED — not pushed", is a lane saying it is not done.
const COUNT = "Executed 12 tests (12 node tests passed)\n";

function laneRepo(t, laneText) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const lane = path.join(repo, "lane.md");
  fs.writeFileSync(lane, laneText);
  return { repo, base, head, lane };
}

const REFUSED = {
  "the real test-clock status line": `${COUNT}Status: NOT DONE-VERIFIED — not pushed; 20 pre-existing script-test failures\n`,
  "lower-case not": `${COUNT}Status: not DONE-VERIFIED\n`,
  "a bare negation": `${COUNT}\nNOT DONE-VERIFIED\n`,
  "a colon answer": `${COUNT}\nDONE-VERIFIED: no\n`,
  "a table cell": `${COUNT}\n| Q-11 skip ended items | DONE-VERIFIED (unit) |\n`,
  "prose": `${COUNT}\nSo the lane as a whole is not DONE-VERIFIED: Q-11 is, Q-12 is not.\n`,
  "a negative status line beside a bare token": `${COUNT}Status: NOT DONE. Nothing pushed.\n\n## DONE-VERIFIED\n`,
  "a Korean status line that negates": `${COUNT}상태: DONE-VERIFIED 아님\n`,
  "a lane status label": `${COUNT}Lane status: NOT DONE-VERIFIED\n\nDONE-VERIFIED\n`,
  "a dash after the label": `${COUNT}Status — NOT DONE-VERIFIED\n\nDONE-VERIFIED\n`,
  "a numbered status line": `${COUNT}1. Status: NOT DONE-VERIFIED\n\nDONE-VERIFIED\n`,
  "a status table row": `${COUNT}| Status | NOT DONE-VERIFIED |\n\nDONE-VERIFIED\n`,
  "a status label with a note": `${COUNT}Status (lane): NOT DONE\n\nDONE-VERIFIED\n`,
  "a negated first line after a BOM": `\uFEFFStatus: NOT DONE-VERIFIED\n${COUNT}\nDONE-VERIFIED\n`,
  "an example inside a fence": `${COUNT}Result: 3 tests FAILING\n\n\`\`\`\nStatus: DONE-VERIFIED\n\`\`\`\n`,
  "an example in an indented code block": `${COUNT}Result: 3 tests FAILING\n\n    Status: DONE-VERIFIED\n`,
  "marks inside the word": `${COUNT}Status: D*ONE-VERIFIE*D\n`,
  "an indented negation beside a heading": `${COUNT}\n## DONE-VERIFIED\n\n    Status: NOT DONE-VERIFIED\n`,
  "a tab-indented negation beside a heading": `${COUNT}\n## DONE-VERIFIED\n\n\tStatus: NOT DONE-VERIFIED\n`,
};

for (const [name, text] of Object.entries(REFUSED)) {
  test(`record and verify-report refuse a lane report that is not DONE-VERIFIED: ${name}`, (t) => {
    const { repo, base, head, lane } = laneRepo(t, text);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.notEqual(recorded.status, 0, "record must refuse the lane report");
    assert.match(recorded.stderr, /LANE-STATUS: .* at .*lane\.md:\d+\. Fix: /);

    // A lane report rewritten after the receipt was recorded is caught when the merge checks it.
    fs.writeFileSync(lane, `${COUNT}Status: DONE-VERIFIED\n`);
    assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]).status, 0);
    fs.writeFileSync(lane, text);
    const reported = run(repo, ["verify-report", head]);
    assert.notEqual(reported.status, 0, "verify-report must refuse the lane report");
    assert.match(reported.stderr, /LANE-STATUS: .* at .*lane\.md:\d+\. Fix: /);
    assert.doesNotMatch(reported.stdout, /carries DONE-VERIFIED/);
  });
}

const ACCEPTED = {
  "a bare line": `${COUNT}\nDONE-VERIFIED\n`,
  "bold": `${COUNT}\n**DONE-VERIFIED**\n`,
  "a heading": `# lane\n\n## DONE-VERIFIED\n\n${COUNT}`,
  "a status line": `${COUNT}Status: DONE-VERIFIED\n`,
  "a Korean status quote": `${COUNT}> 상태: DONE-VERIFIED\n`,
  "a numbered status line": `${COUNT}1. Status: DONE-VERIFIED\n`,
  "a status table row": `${COUNT}| Status | DONE-VERIFIED |\n`,
  "CRLF line ends": `${COUNT.replace("\n", "\r\n")}Status: DONE-VERIFIED\r\n`,
  "a fenced example beside the real line": `${COUNT}Status: DONE-VERIFIED\n\n\`\`\`\nStatus: DONE-VERIFIED\n\`\`\`\n`,
};

for (const [name, text] of Object.entries(ACCEPTED)) {
  test(`verify-report accepts a DONE-VERIFIED lane report: ${name}`, (t) => {
    const { repo, base, head, lane } = laneRepo(t, text);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.equal(recorded.status, 0, recorded.stderr);
    const reported = run(repo, ["verify-report", head]);
    assert.equal(reported.status, 0, reported.stderr);
    assert.match(reported.stdout, /carries DONE-VERIFIED: Executed 12 tests/);
  });
}

// The independent review report has to approve on its verdict line; the word "approve" in a sentence is not a verdict.
function reviewRepo(t, reviewText) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  fs.writeFileSync(path.join(repo, "report.md"), `# review\n\n${reviewText}\n\nReviewer: ${REVIEWER}\nUnproven: none\n`);
  stampReport(repo, head);
  const lane = path.join(repo, "lane.md");
  fs.writeFileSync(lane, `${COUNT}Status: DONE-VERIFIED\n`);
  return { repo, base, head, lane };
}

const VERDICT_REFUSED = {
  "not approved": "Verdict: NOT APPROVED",
  "request changes that mentions approve": "Verdict: REQUEST_CHANGES, would APPROVE after the fix",
  "a sentence": "I cannot approve this yet; the tests did not run.",
  "request changes with an approving finding recommendation": "Verdict: REQUEST_CHANGES\n\n- B1 race in X\n  - recommendation: approve once the race in X is fixed",
  "two verdicts that disagree": "Verdict: REQUEST_CHANGES\n\nVerdict: APPROVE",
  "a fenced example above the real verdict": "```\nVerdict: APPROVE\n```\n\nVerdict: REQUEST_CHANGES",
  "a fenced example alone": "```\nVerdict: APPROVE\n```",
  "approve with a hyphenated condition": "Verdict: APPROVE-pending the blocker fix",
  "a lower-case question": "Verdict: approve? No.",
  "approved with changes requested": "Verdict: APPROVED WITH CHANGES REQUESTED",
  "an indented verdict that disagrees": "Verdict: APPROVE\n\n    Verdict: REQUEST_CHANGES",
  "a tab-indented verdict alone": "\tVerdict: APPROVE",
};

for (const [name, text] of Object.entries(VERDICT_REFUSED)) {
  test(`record refuses an independent APPROVE whose report does not approve: ${name}`, (t) => {
    const { repo, base, head, lane } = reviewRepo(t, text);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.notEqual(recorded.status, 0, "record must refuse a report that does not approve");
    assert.match(recorded.stderr, /REPORT-VERDICT: .* at .*report\.md:\d+\. Fix: /);
  });
}

const VERDICT_ACCEPTED = {
  "plain": "Verdict: APPROVE",
  "bold with a note": "- recommendation: **APPROVE** (no CRITICAL/HIGH findings)",
  "Korean label": "> 판정: **APPROVE** (codeQualityStatus: **WATCH**)",
  "heading": "## Verdict: APPROVE",
  "bold line": "**Verdict: APPROVE**",
  "approved": "Verdict: APPROVED",
  "a dash note": "Verdict: APPROVE — no blockers",
  "a tab-indented bullet": "- B1 fixed\n\t- recommendation: APPROVE",
  "CRLF line ends": "Verdict: APPROVE\r",
};

for (const [name, text] of Object.entries(VERDICT_ACCEPTED)) {
  test(`record accepts an independent APPROVE with a verdict line: ${name}`, (t) => {
    const { repo, base, head, lane } = reviewRepo(t, text);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.equal(recorded.status, 0, recorded.stderr);
    assert.equal(run(repo, ["verify-report", head]).status, 0);
  });
}

test("record refuses an Unproven line that is none with an exception", (t) => {
  const { repo, base, head, lane } = reviewRepo(t, "Verdict: APPROVE\nUnproven: none, except the UI wiring");
  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
  assert.notEqual(recorded.status, 0);
  assert.match(recorded.stderr, /REPORT-UNPROVEN: .*except the UI wiring/);
});

test("record accepts an APPROVE report whose Unproven line ends in CRLF", (t) => {
  const { repo, base, head, lane } = reviewRepo(t, "Verdict: APPROVE");
  const report = path.join(repo, "report.md");
  fs.writeFileSync(report, fs.readFileSync(report, "utf8").replace(/\n/g, "\r\n"));
  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
});

test("verify-report refuses a lane report it cannot read", (t) => {
  const { repo, base, head, lane } = laneRepo(t, `${COUNT}Status: DONE-VERIFIED\n`);
  assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]).status, 0);
  fs.chmodSync(lane, 0o000);
  const reported = run(repo, ["verify-report", head]);
  fs.chmodSync(lane, 0o644);
  assert.notEqual(reported.status, 0, "an unreadable lane report must not pass");
  assert.match(reported.stderr, /LANE-STATUS: cannot read the lane report .*lane\.md/);
});

// A self receipt has no second reader: its lane report is the only evidence, so it carries the same lane status line
// and an approving verdict line, and names the head.
function selfRepo(t) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  return { repo, base, head, report: path.join(repo, "lane.md") };
}

const selfReport = (head, body) => `# docs lane\n\nReviewed head: ${head}\n${body}\nChanged: docs/x.md\n`;
const recordSelfWith = (repo, base, head, report) =>
  run(repo, ["record", "--self", "--range", `${base}..${head}`, "--reviewer", "docs-lane", "--verdict", "APPROVE", "--report", report]);

const SELF_GOOD = "Verdict: APPROVE\nStatus: DONE-VERIFIED\n";
const SELF_REFUSED = {
  "a lane that is NOT DONE-VERIFIED": ["Verdict: APPROVE\nStatus: NOT DONE-VERIFIED — 20 failures\nExecuted 3 tests\n", /LANE-STATUS: .* at .*lane\.md:\d+\. Fix: /],
  "no status line": ["Verdict: APPROVE\nExecuted 3 tests\n", /LANE-STATUS: the lane report has no status line/],
  "approve only in prose": ["Status: DONE-VERIFIED\nThe author will approve later.\n", /REPORT-VERDICT: .* at .*lane\.md:\d+\. Fix: /],
};

for (const [name, [body, reason]] of Object.entries(SELF_REFUSED)) {
  test(`record --self and verify-report refuse a self report with ${name}`, (t) => {
    const { repo, base, head, report } = selfRepo(t);
    fs.writeFileSync(report, selfReport(head, body));
    const recorded = recordSelfWith(repo, base, head, report);
    assert.notEqual(recorded.status, 0, "record --self must refuse the report");
    assert.match(recorded.stderr, reason);
    assert.equal(fs.existsSync(path.join(receiptDir(repo), `${head}.self.json`)), false, "no receipt may be written");

    // A report rewritten after the receipt was recorded is caught when the merge checks it.
    fs.writeFileSync(report, selfReport(head, SELF_GOOD));
    assert.equal(recordSelfWith(repo, base, head, report).status, 0);
    fs.writeFileSync(report, selfReport(head, body));
    const reported = run(repo, ["verify-report", head]);
    assert.notEqual(reported.status, 0, "verify-report must refuse the report");
    assert.match(reported.stderr, reason);
  });
}

test("record --self, verify and verify-report accept a self report that is DONE-VERIFIED and approves", (t) => {
  const { repo, base, head, report } = selfRepo(t);
  fs.writeFileSync(report, selfReport(head, SELF_GOOD));
  const recorded = recordSelfWith(repo, base, head, report);
  assert.equal(recorded.status, 0, recorded.stderr);
  const verified = run(repo, ["verify", "--base", base, head]);
  assert.equal(verified.status, 0, verified.stderr);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
});

// Receipts whose head landed before HARDENED_SINCE verify as they were recorded: the lane status and verdict line
// rules came later. Only real history has such a head, so the fixture borrows this checkout's objects.
test("verify-report keeps the loose lane status and approval checks for a legacy receipt", (t) => {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), `${here}\n`);
  const rules = fs.readFileSync(path.join(__dirname, "lib", "report-rules.sh"), "utf8");
  const pin = rules.match(/^HARDENED_SINCE=([0-9a-f]{40})$/m)[1];
  const head = git(repo, "rev-parse", `${pin}^`);
  const base = git(repo, "rev-parse", `${head}^`);
  const report = path.join(repo, "report.md");
  fs.writeFileSync(report, "# review\n\nLooks fine, I approve.\n\nNo verdict line here.\nEnd.\n");
  const lane = path.join(repo, "lane.md");
  fs.writeFileSync(lane, `> 상태: 1차 종료 기록(역사), 결과는 DONE-VERIFIED\n\n${COUNT}`);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  const receipt = path.join(receiptDir(repo), `${head}.json`);
  fs.writeFileSync(receipt, JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "independent-reviewer", verdict: "APPROVE",
    reportPath: report, laneReportPath: lane, recordedAt: new Date().toISOString(),
  }, null, 2));
  assert.match(run(repo, ["verify-report", head]).stderr, /RECEIPT-FORMAT: /, "a legacy receipt counts only when grandfathered");
  const copy = grandfatheredScripts(t);
  copy.grandfather(receipt);
  const result = copy.run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /carries DONE-VERIFIED: Executed 12 tests/);

  fs.writeFileSync(lane, `${COUNT}Status: in progress\n`);
  const refused = copy.run(repo, ["verify-report", head]);
  assert.notEqual(refused.status, 0, "a legacy lane report with no DONE-VERIFIED at all still fails");
});
