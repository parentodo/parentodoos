const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { git, run, makeRepo, commit, record, stampReport } = require("./review-receipt.fixture.js");

// The status and verdict line rules, read straight from report-rules.sh so each shape costs one awk run. The last
// tests drive record and verify-report end to end on the shapes the round-3 review named.
const RULES = path.join(__dirname, "lib", "report-rules.sh");
const FENCE = "```";

function problem(t, fn, text) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "report-lines-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "report.md");
  fs.writeFileSync(file, text);
  const result = spawnSync("bash", ["-c", 'source "$1" && "$2" "$3"', "bash", RULES, fn, file], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

const DONE = "Status: DONE-VERIFIED\n";
// The shape of the real test-clock lane report (the defect this branch fixes): the lane's status at the top, no
// round headings, per-item sections below.
const TEST_CLOCK = "\nStatus: NOT DONE-VERIFIED — not pushed; 20 pre-existing script-test failures (details below)\n\n" +
  "# Lane test-clock (fix/test-clock-flakes), 2026-11-23\n\n## Commits (one per file)\n- 7af8e5d1 test(sim-guard): freeze the clock\n\n" +
  "## Verify\n- node --test scripts/build/*.test.js: 299 tests, 279 pass, 20 fail.\n\n## Blocked\nThe gate is red.\n";
// The shape of the real decided-uncovered lane report: a handoff at the top, then appended rounds, one of them
// superseded in place, the last one done.
const DECIDED_UNCOVERED = (top) => "\n# Lane decided-uncovered — HANDOFF\n\n" + top + "\n\n## Rule table\n| Rule | State |\n|---|---|\n| Q-11 | open |\n\n" +
  "## Round 2 (this machine), 2026-11-22\n### Commits\n" + FENCE + "\n4dd951fb feat(ios): derive the interval status a revert would leave\n" + FENCE + "\n\n" +
  "## Round 3\n\nStatus: not verified. The final iOS runs did not run. Head 15a673fd.\n\n" +
  "## Round 4\n\nRound 4 status (superseded by Round 5 below): DONE-VERIFIED\n### Executed (final green gate): 2396 tests\n\n" +
  "## Round 5 (M4, 2026-11-23)\n\nExecuted 2401 tests\n\n" + DONE;
// The shape of the real formal-sg lane report: two done lines at the top (one with a free note), a lettered sub-round,
// and the last round done.
const FORMAL_SG = "\nStatus: DONE-VERIFIED\n\nStatus: DONE-VERIFIED. All tests passed. The unit command passed with a thin margin.\n\n" +
  "## Round 2 (2026-11-22, M4)\nFixed the review items.\n\n## Round 2b (lead, 2026-11-22)\nLead notes.\n\n" +
  "## Round 3 (merge dev/build, 2026-11-22)\nExecuted 812 tests\n\n" + DONE;
// The shape of the real formal-fm and formal-gw lane reports: a bare DONE-VERIFIED closes each round, and a round has
// sub-headings that start with "Round".
const FORMAL_FM = "# Lane FM report\n\n## Acceptance\nall green\n\nDONE-VERIFIED\n\n## Round 2 (2026-11-22)\n\n### Round 2 acceptance\nall green\n\n" +
  "DONE-VERIFIED\n\n# Round 3 (M4, 2026-11-22)\n\n### Per item\nfixed\n\nDONE-VERIFIED\n";

// A copy of the real decided-uncovered lane report: a handoff "Status: NOT DONE." above its first round heading, a
// round that was not verified, a superseded round, and a done last round.
const REAL_DECIDED_UNCOVERED = fs.readFileSync(path.join(__dirname, "fixtures", "decided-uncovered-lane.md"), "utf8");

const STATUS_ACCEPTED = {
  // Round 6: with round headings, only the last round counts; the handoff summary above them is history.
  "the real decided-uncovered report": REAL_DECIDED_UNCOVERED,
  "the decided-uncovered shape as handed off": DECIDED_UNCOVERED("Status: NOT DONE. No commits, nothing pushed."),
  "a top summary blocked above a done round": "Status: BLOCKED — 3 failing\n\n# Round 2\n\n" + DONE,
  "a top summary with a prefixed negation above a done round": "Overall status: FAILED\n\n## Round 2\n\n" + DONE,
  "the decided-uncovered shape once its top line is edited": DECIDED_UNCOVERED(DONE),
  "the decided-uncovered shape with no top status line": DECIDED_UNCOVERED("Handed off before any commit."),
  "the formal-sg shape": FORMAL_SG,
  "the formal-fm shape": FORMAL_FM,
  "a blocked round followed by a done round": "## Round 1\n\nStatus: BLOCKED — the gate is red\n\n## Round 2\n\n" + DONE,
  "a fenced sample in an earlier round": "## Round 1\n" + FENCE + "\nStatus: NOT DONE-VERIFIED\n" + FENCE + "\n## Round 2\n" + DONE,
};

const STATUS_REFUSED = {
  // B3: an appended section without a round heading cannot outvote the report's status.
  "the test-clock shape with a done item appended": ["line 2:", TEST_CLOCK + "\n## Q-11\nStatus: DONE-VERIFIED\n"],
  "a negated status and a later done section": ["line 1:", "Status: NOT DONE-VERIFIED — 20 failures\n\n## Section\n" + DONE],
  "a blocked last round under a done top summary": ["line 5:", DONE + "\n# Round 2\n\nStatus: BLOCKED — 3 failing\n"],
  "a done round followed by a blocked round": ["line 7:", "## Round 1\n\n" + DONE + "\n## Round 2\n\nStatus: BLOCKED — the gate is red\n"],
  "a done and a blocked line in the last round": ["line 4:", "## Round 2\n" + DONE + "\nStatus: BLOCKED\n"],
  "a blocked last round with a prefixed label": ["line 4:", "## Round 1\n" + DONE + "## Round 2\nRound 2 status: BLOCKED — 3 failing\n"],
  "a blocked last round written as its heading": ["missing 3:", "## Round 1\n" + DONE + "## Round 2: BLOCKED\n"],
  "a blocked last round written in bold": ["missing 3:", "## Round 1\n" + DONE + "## Round 2\n**BLOCKED**\n"],
  "a blocked last round written as prose": ["missing 3:", "## Round 1\n" + DONE + "## Round 2\nThis is NOT DONE-VERIFIED any more.\n"],
  "a last round with no status under a done top line": ["missing 5:", DONE + "\n# Lane build-guards\n\n# Round 2\nFixed B1.\n"],
  "a round heading inside a fence": ["line 2:", "## Round 1\nStatus: BLOCKED\n" + FENCE + "\n## Round 2\n" + DONE + FENCE + "\n"],
  "a bare token after a blocked status": ["line 1:", "Status: BLOCKED\n\n## DONE-VERIFIED\n"],
  // Words in front can negate a label, so a wider label form refuses but never accepts.
  "a prefixed done label in the last round": ["missing 3:", "# Round 1\nStatus: BLOCKED\n# Round 2\nRound 2 status: DONE-VERIFIED\n"],
  "a previous status alone": ["missing 1:", "Previous status: DONE-VERIFIED\n"],
  "a superseded round status alone": ["missing 1:", "Round 4 status (superseded by Round 5 below): DONE-VERIFIED\n"],
  "a hyphen-separated done status alone": ["missing 1:", "Status - DONE-VERIFIED\n"],
  // Round-2 S2: a fenced line never accepts but still refuses, and an unclosed fence refuses where it opens.
  "a fenced negation after the done line": ["line 3:", DONE + FENCE + "\nStatus: NOT DONE-VERIFIED\n" + FENCE + "\n"],
  "an unclosed fence after the done line": ["fence 2:", "## DONE-VERIFIED\n" + FENCE + "\nStatus: NOT DONE-VERIFIED — 3 failing\n"],
  "an unclosed tilde fence in the last round": ["fence 4:", "## Round 1\n" + DONE + "## Round 2\n~~~\n" + DONE],
  // Round-2 S3: status labels with words in front, a hyphen separator or no separator before NOT.
  ...Object.fromEntries([
    "Final status: NOT DONE-VERIFIED", "Current status: NOT DONE", "Overall status: FAILED", "Status - NOT DONE-VERIFIED",
    "Status NOT DONE-VERIFIED", "Lane-status: NOT DONE", "최종 상태: 미완료", "종합 상태: 미완료", "Round #2 status: BLOCKED",
    "Lane's status: NOT DONE",
  ].map((label) => ["the prefixed label \"" + label + "\"", ["line 3:", DONE + "\n" + label + "\n"]])),
};

for (const [name, text] of Object.entries(STATUS_ACCEPTED)) {
  test("lane status accepts " + name, (t) => {
    assert.equal(problem(t, "lane_status_problem", text), "");
  });
}

for (const [name, [where, text]] of Object.entries(STATUS_REFUSED)) {
  test("lane status refuses " + name, (t) => {
    const hit = problem(t, "lane_status_problem", text);
    assert.ok(hit.startsWith(where), "expected " + where + " got " + hit);
  });
}

const VERDICT_REFUSED = {
  // Round-2 S1: verdict labels with words in front, a note in parentheses or another separator, and a decision line.
  ...Object.fromEntries([
    "Final verdict: REQUEST_CHANGES", "Overall verdict: REQUEST_CHANGES", "Verdict (round 1): REQUEST_CHANGES",
    "Verdict — REQUEST_CHANGES", "| Verdict | REQUEST_CHANGES |", "Decision: REQUEST_CHANGES", "Final recommendation: REQUEST_CHANGES",
  ].map((line) => ["\"" + line + "\" next to an approval", ["line 3:", "Verdict: APPROVE\n\n" + line + "\n"]])),
  // Round-2 S4: a note after APPROVE can make it conditional, so nothing may follow it.
  ...Object.fromEntries([
    "Verdict: APPROVE - pending the blocker fix", "Verdict: APPROVE (once B1 is fixed)",
    "Verdict: APPROVE — no, REQUEST_CHANGES until B1 is fixed", "Verdict: APPROVE — no blockers",
    "판정: **APPROVE** (codeQualityStatus: **WATCH**)", "- recommendation: **APPROVE** (no CRITICAL/HIGH findings)",
  ].map((line) => ["\"" + line + "\"", ["line 1:", line + "\n"]])),
  "a fenced verdict that disagrees": ["line 3:", "Verdict: APPROVE\n" + FENCE + "\nVerdict: REQUEST_CHANGES\n" + FENCE + "\n"],
  "an unclosed fence after the approval": ["fence 2:", "Verdict: APPROVE\n" + FENCE + "\nVerdict: REQUEST_CHANGES\n"],
  "a fenced approval alone": ["missing 1:", FENCE + "\nVerdict: APPROVE\n" + FENCE + "\n"],
  // Words in front or a note in parentheses can make an approval tentative, so those forms never accept.
  "a prefixed approval alone": ["missing 1:", "Final verdict: APPROVE\n"],
  "a draft approval alone": ["missing 1:", "Draft verdict: APPROVE\n"],
  "an approval with a note in the label alone": ["missing 1:", "Verdict (not final): APPROVE\n"],
};

const VERDICT_ACCEPTED = {
  "plain": "Verdict: APPROVE\n",
  "bold label": "**Verdict:** APPROVE\n",
  "a prefixed approval next to a plain one": "Final verdict: APPROVE\n\nVerdict: APPROVE\n",
  "approved with a period": "Verdict: APPROVED.\n",
  "a quoted probe in a finding": "- \"Final verdict: REQUEST_CHANGES\"\n- \"Decision: REQUEST_CHANGES\"\n\nVerdict: APPROVE\n",
  "a decision that is not a verdict": "- Owner decision needed: change the contract wording, or the code.\n\nVerdict: APPROVE\n",
};

for (const [name, [where, text]] of Object.entries(VERDICT_REFUSED)) {
  test("verdict refuses " + name, (t) => {
    const hit = problem(t, "verdict_problem", text);
    assert.ok(hit.startsWith(where), "expected " + where + " got " + hit);
  });
}

for (const [name, text] of Object.entries(VERDICT_ACCEPTED)) {
  test("verdict accepts " + name, (t) => {
    assert.equal(problem(t, "verdict_problem", text), "");
  });
}

// End to end: record and verify-report on the reviewer's B3 probe and on an accepted multi-round report.
function landing(t, lane) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  fs.writeFileSync(path.join(repo, "report.md"), "# review\n\nVerdict: APPROVE\n\nUnproven: none\n");
  stampReport(repo, head);
  const lanePath = path.join(repo, "lane.md");
  fs.writeFileSync(lanePath, "Executed 12 tests\n" + lane);
  return { repo, range: base + ".." + head, head, lane: lanePath };
}

test("record refuses the test-clock shape with a done item appended", (t) => {
  const { repo, range, lane } = landing(t, TEST_CLOCK + "\n## Q-11\nStatus: DONE-VERIFIED\n");
  const recorded = record(repo, range, "APPROVE", ["--evidence", lane]);
  assert.notEqual(recorded.status, 0, "an appended section must not outvote the lane's status");
  assert.match(recorded.stderr, /LANE-STATUS: a status line in the lane report's last round is not DONE-VERIFIED .* at .*lane\.md:3\. Fix: /);
});

test("record and verify-report accept the real decided-uncovered report, handoff line and all", (t) => {
  const { repo, range, head, lane } = landing(t, REAL_DECIDED_UNCOVERED);
  const recorded = record(repo, range, "APPROVE", ["--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
});

test("record and verify-report name a not-done summary above the first round heading without refusing it", (t) => {
  const warning = /warning: the summary above the first round heading is not done \(Status: NOT DONE\. No commits, nothing pushed\..*\) at .*lane\.md:6\. Only the last round counts/;
  const { repo, range, head, lane } = landing(t, REAL_DECIDED_UNCOVERED);
  const recorded = record(repo, range, "APPROVE", ["--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
  assert.match(recorded.stderr, warning);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
  assert.match(reported.stderr, warning);

  const done = landing(t, DECIDED_UNCOVERED(DONE));
  const quiet = record(done.repo, done.range, "APPROVE", ["--evidence", done.lane]);
  assert.equal(quiet.status, 0, quiet.stderr);
  assert.doesNotMatch(quiet.stderr, /warning: the summary above/);
});

test("record and verify-report accept a multi-round report whose last round is done", (t) => {
  const { repo, range, head, lane } = landing(t, DECIDED_UNCOVERED(DONE));
  const recorded = record(repo, range, "APPROVE", ["--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
});
