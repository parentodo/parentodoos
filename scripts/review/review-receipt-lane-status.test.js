const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { REVIEWER, git, run, makeRepo, commit, record, stampReport } = require("./review-receipt.fixture.js");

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
};

for (const [name, text] of Object.entries(VERDICT_REFUSED)) {
  test(`record refuses an independent APPROVE whose report does not approve: ${name}`, (t) => {
    const { repo, base, head, lane } = reviewRepo(t, text);
    const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", lane]);
    assert.notEqual(recorded.status, 0, "record must refuse a report that does not approve");
    assert.match(recorded.stderr, /REPORT-VERDICT: .* at .*report\.md:1\. Fix: /);
  });
}

const VERDICT_ACCEPTED = {
  "plain": "Verdict: APPROVE",
  "bold with a note": "- recommendation: **APPROVE** (no CRITICAL/HIGH findings)",
  "Korean label": "> 판정: **APPROVE** (codeQualityStatus: **WATCH**)",
  "heading": "## Verdict: APPROVE",
  "bold line": "**Verdict: APPROVE**",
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
