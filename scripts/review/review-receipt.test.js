const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { checkerPath, hooksPath, gitEnv, git, run, makeRepo, commit, record, receiptDir } = require("./review-receipt.fixture.js");

test("verify covers a merge commit through its merged parent", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commit(repo, "lane work");
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "lane");

  const merged = run(repo, ["verify", "HEAD"]);
  assert.equal(merged.status, 0, merged.stderr);
  assert.match(merged.stdout, /covers merged parent/);
});

test("a non-merge commit after the merge still needs its own receipt", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commit(repo, "lane work");
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "lane");
  commit(repo, "unreviewed follow-up");

  const result = run(repo, ["verify", "HEAD"]);
  assert.notEqual(result.status, 0);
});

test("a lane merging the base keeps needing its own receipt", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  commit(repo, "lane work");
  assert.equal(record(repo, `${base}..${git(repo, "rev-parse", "HEAD")}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "integration work");
  git(repo, "checkout", "-q", "lane");
  commit(repo, "more lane work");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge dev/build into lane", "dev/build");

  const result = run(repo, ["verify", "HEAD"]);
  assert.notEqual(result.status, 0, "a lane-side merge must not inherit the base receipt");
});

test("verify fails with no receipt", (t) => {
  const repo = makeRepo(t);
  const result = run(repo, ["verify"]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /no receipt for/);
});

test("verify fails when the receipt base is a different line", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "side");
  const sideCommit = commit(repo, "side work");
  git(repo, "checkout", "-q", "main");
  const head = commit(repo, "main work");

  const recorded = record(repo, `${sideCommit}..${head}`);
  assert.notEqual(recorded.status, 0, "record now refuses a base that is not on the head's line");
  assert.match(recorded.stderr, /is not an ancestor of head/);

  const receipts = path.join(repo, ".git", "parentodo-review-receipts");
  fs.mkdirSync(receipts, { recursive: true });
  fs.writeFileSync(path.join(receipts, `${head}.json`), JSON.stringify({
    baseSha: sideCommit,
    headSha: head,
    range: `${sideCommit}..${head}`,
    reviewer: "side-reviewer",
    verdict: "APPROVE",
    reportPath: "/tmp/review.md",
    recordedAt: new Date().toISOString(),
  }));
  const result = run(repo, ["verify", head]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /wrong base for/);
  assert.match(result.stderr, /is not on the reviewed line/);
  assert.notEqual(base, sideCommit);
});

test("verify fails when the receipt range stops before the head", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const reviewed = commit(repo, "reviewed work");
  assert.equal(record(repo, `${base}..${reviewed}`).status, 0);
  const later = commit(repo, "unreviewed work");

  const result = run(repo, ["verify", later]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /range does not cover/);
});

test("verify fails on a REQUEST_CHANGES receipt", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`, "REQUEST_CHANGES").status, 0);

  const result = run(repo, ["verify"]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /verdict is REQUEST_CHANGES/);
});

test("verify passes on an APPROVE receipt that covers the head", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`).status, 0);

  const result = run(repo, ["verify"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /APPROVE receipt/);
});

test("record refuses a report file that does not exist", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const result = run(repo, [
    "record",
    "--range", `${base}..${head}`,
    "--reviewer", "reviewer-1",
    "--verdict", "APPROVE",
    "--report", path.join(repo, "missing.md"),
  ]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /report path does not exist/);
  assert.equal(fs.existsSync(receiptDir(repo)), false);
});

test("record refuses a head that is not the worktree HEAD unless allowed", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  commit(repo, "later work");

  const refused = record(repo, `${base}..${head}`);
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /is not this worktree's HEAD/);

  const allowed = record(repo, `${base}..${head}`, "APPROVE", ["--allow-non-head"]);
  assert.equal(allowed.status, 0, allowed.stderr);
  assert.equal(fs.existsSync(path.join(receiptDir(repo), `${head}.json`)), true);
});

test("check-review-receipts.sh enforces the same rule for CI", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");

  const before = spawnSync("bash", [checkerPath, `${base}..${head}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.notEqual(before.status, 0);
  assert.match(before.stderr, /no receipt for/);

  assert.equal(record(repo, `${base}..${head}`).status, 0);
  const after = spawnSync("bash", [checkerPath, `${base}..${head}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.equal(after.status, 0, after.stderr);
});

test("the pre-merge-commit hook blocks a merge until a receipt exists", (t) => {
  const repo = makeRepo(t);
  git(repo, "config", "core.hooksPath", hooksPath);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "feature");
  const featureHead = commit(repo, "feature work");
  git(repo, "checkout", "-q", "main");

  const blocked = spawnSync("git", ["merge", "--no-ff", "-m", "merge feature", "feature"], {
    cwd: repo, encoding: "utf8", env: gitEnv(),
  });
  assert.notEqual(blocked.status, 0);
  assert.match(`${blocked.stdout}${blocked.stderr}`, /no receipt for/);
  spawnSync("git", ["merge", "--abort"], { cwd: repo, encoding: "utf8", env: gitEnv() });

  assert.equal(record(repo, `${base}..${featureHead}`, "APPROVE", ["--allow-non-head"]).status, 0);
  const merged = spawnSync("git", ["merge", "--no-ff", "-m", "merge feature", "feature"], {
    cwd: repo, encoding: "utf8", env: gitEnv(),
  });
  assert.equal(merged.status, 0, merged.stderr);
});

test("the pre-merge-commit hook refuses a review report that does not say APPROVE", (t) => {
  const repo = makeRepo(t);
  git(repo, "config", "core.hooksPath", hooksPath);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "vague");
  const head = commit(repo, "vague work");
  git(repo, "checkout", "-q", "main");
  assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--allow-non-head"]).status, 0);
  fs.writeFileSync(
    path.join(repo, "report.md"),
    "# review\n\nI looked at the diff.\n\nIt seems fine to me.\n\nNo blockers noticed.\n"
  );
  const merged = spawnSync("git", ["merge", "--no-ff", "-m", "merge vague", "vague"], {
    cwd: repo, encoding: "utf8", env: gitEnv(),
  });
  assert.notEqual(merged.status, 0, "a receipt whose report never says APPROVE must not merge");
  assert.match(`${merged.stdout}${merged.stderr}`, /no approval line/);
});

test("install-git-hooks.sh sets a relative hooksPath and is idempotent", (t) => {
  const repo = makeRepo(t);
  const scripts = path.join(repo, "scripts", "build");
  fs.mkdirSync(path.join(scripts, "git-hooks"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "..", "build", "install-git-hooks.sh"), path.join(scripts, "install-git-hooks.sh"));
  fs.cpSync(path.join(__dirname, "..", "build", "git-hooks"), path.join(scripts, "git-hooks"), { recursive: true });
  const install = path.join(scripts, "install-git-hooks.sh");
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };

  for (let pass = 0; pass < 2; pass += 1) {
    const result = spawnSync("sh", [install], { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
  }
  assert.equal(git(repo, "config", "core.hooksPath"), "scripts/build/git-hooks");
  for (const hook of ["pre-commit", "commit-msg", "pre-merge-commit", "pre-push", "post-merge"]) {
    assert.equal(fs.statSync(path.join(repo, "scripts", "build", "git-hooks", hook)).mode & 0o111, 0o111, hook);
  }
  assert.equal(spawnSync("sh", [install, "--check"], { cwd: repo, encoding: "utf8", env }).status, 0);
});

// Makefile:16 set core.hooksPath to .githooks until 2026-11-21, which disarmed the receipt gate on every clone that ran "make setup".
test("install-git-hooks.sh --check refuses a clone armed with the old .githooks path and changes nothing", (t) => {
  const repo = makeRepo(t);
  const scripts = path.join(repo, "scripts", "build");
  fs.cpSync(path.join(__dirname, "..", "build", "git-hooks"), path.join(scripts, "git-hooks"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "..", "build", "install-git-hooks.sh"), path.join(scripts, "install-git-hooks.sh"));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };
  const check = () => spawnSync("sh", [path.join(scripts, "install-git-hooks.sh"), "--check"], { cwd: repo, encoding: "utf8", env });

  const unset = check();
  assert.equal(unset.status, 1);
  assert.match(unset.stderr, /\[HOOKS\] core\.hooksPath is "" but must be scripts\/build\/git-hooks.*Fix: run scripts\/install-git-hooks\.sh/);

  git(repo, "config", "core.hooksPath", ".githooks");
  const old = check();
  assert.equal(old.status, 1);
  assert.match(old.stderr, /core\.hooksPath is "\.githooks"/);
  assert.equal(git(repo, "config", "core.hooksPath"), ".githooks", "--check must not change the setting");

  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  fs.chmodSync(path.join(scripts, "git-hooks", "pre-push"), 0o644);
  const disarmed = check();
  assert.equal(disarmed.status, 1);
  assert.match(disarmed.stderr, /pre-push is missing or not executable/);
});

test("record refuses an evidence file that does not exist", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");

  const result = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", path.join(repo, "missing-lane.md")]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /evidence path does not exist/);
  assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt may be written for missing lane evidence");
});

test("verify-report passes when the lane report has DONE-VERIFIED and 'Test run with 12 tests'", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const laneReport = path.join(repo, "lane.md");
  fs.writeFileSync(
    laneReport,
    "# lane\n\n## DONE-VERIFIED\n\n✔ Test run with 12 tests in 3 suites passed after 0.400 seconds.\n"
  );

  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", laneReport]);
  assert.equal(recorded.status, 0, recorded.stderr);
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  assert.equal(receipt.laneReportPath, laneReport);

  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /lane report/);
  assert.match(result.stdout, /Test run with 12 tests/);
});

test("verify-report fails when the lane report only claims 'Executed 0 tests'", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const laneReport = path.join(repo, "lane.md");
  fs.writeFileSync(laneReport, "# lane\n\n## DONE-VERIFIED\n\n✔ Executed 0 tests in 0.100 seconds.\n");

  assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--evidence", laneReport]).status, 0);

  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "a zero-test lane report must not pass");
  assert.match(result.stderr, /N>0/);
});

test("verify-report warns but passes for a legacy receipt with no laneReportPath", (t) => {
  // Legacy means the receipt head landed on dev/build before HARDENED_SINCE. Only real history has such a head, so
  // the fixture borrows this checkout's objects and points a receipt at the parent of the pin.
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), `${here}\n`);
  const rules = fs.readFileSync(path.join(__dirname, "lib", "report-rules.sh"), "utf8");
  const pin = rules.match(/^HARDENED_SINCE=([0-9a-f]{40})$/m)[1];
  const head = git(repo, "rev-parse", `${pin}^`);
  const base = git(repo, "rev-parse", `${head}^`);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "independent-reviewer", verdict: "APPROVE",
    reportPath: path.join(repo, "report.md"), recordedAt: new Date().toISOString(),
  }, null, 2));

  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /warning: .* no laneReportPath/);
  assert.match(result.stdout, /review report/);
});

test("verify-report refuses an independent receipt with no laneReportPath", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`).status, 0);

  const file = path.join(receiptDir(repo), `${head}.json`);
  const receipt = JSON.parse(fs.readFileSync(file, "utf8"));
  delete receipt.laneReportPath;
  fs.writeFileSync(file, JSON.stringify(receipt, null, 2));

  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "a receipt without lane evidence must not pass");
  assert.match(result.stderr, /LANE-REPORT: .* names no lane report.*Fix: record the receipt again with --evidence/);
});

function verifyLaneReport(t, text) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const laneReport = path.join(repo, "lane.md");
  fs.writeFileSync(laneReport, text);
  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", laneReport]);
  assert.equal(recorded.status, 0, recorded.stderr);
  return run(repo, ["verify-report", head]);
}

const REFUSED_STATUSES = {
  "an unverified status that names DONE-VERIFIED": "# lane\n\nExecuted 12 tests\n\nStatus: DONE-UNVERIFIED (not DONE-VERIFIED). The unit phase failed.\n",
  "a NOT DONE-VERIFIED status": "# lane\n\nExecuted 12 tests\n\nStatus: NOT DONE-VERIFIED. Not pushed.\n",
  "a later round that is not verified": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\nStatus: SYNCED, ready for gate (not DONE-VERIFIED: the gate is not run).\n",
  "a later round with a bold status label": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\n**Status**: DONE-UNVERIFIED\n",
  "a later round with a lowercase status label": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\nstatus: DONE-UNVERIFIED (gate failed)\n",
  "a later round with a space before the colon": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\nStatus : FAILED\n",
  "a later round with a DONE-UNVERIFIED heading": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\n## DONE-UNVERIFIED\n",
  "a later round with CRLF line ends": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\nstatus: FAILED\n".replace(/\n/g, "\r\n"),
  "a later round inside a code block": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\n```\nStatus: FAILED\n```\n",
  "a later round inside a quote": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\n> Status: FAILED\n",
  "a later round indented with a tab": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\n\tStatus: FAILED\n",
  "a later round inside an unclosed code block": "# lane\n\n## Round 1\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n\n## Round 2\n\nExecuted 3 tests\n\n```\nStatus: FAILED\n",
  "a verified status only inside a code block": "# lane\n\nExecuted 12 tests\n\nStatus: FAILED\n\n```\nStatus: DONE-VERIFIED\n```\n",
  "a verified status only inside a quote": "# lane\n\nExecuted 12 tests\n\nStatus: FAILED\n\n> Status: DONE-VERIFIED\n",
  "a verified status only in an indented block": "# lane\n\nExecuted 12 tests\n\nStatus: FAILED\n\n    Status: DONE-VERIFIED\n",
  "a DONE-VERIFIED marker only inside a code block": "# lane\n\nExecuted 12 tests\n\nStatus: FAILED\n\n~~~\nDONE-VERIFIED\n~~~\n",
  "DONE-VERIFIED only inside a sentence": "# lane\n\nExecuted 12 tests\n\nRound 4 status (superseded by Round 5 below): DONE-VERIFIED\n",
};
for (const [name, text] of Object.entries(REFUSED_STATUSES)) {
  test(`verify-report refuses a lane report with ${name}`, (t) => {
    const result = verifyLaneReport(t, text);
    assert.notEqual(result.status, 0, "only a DONE-VERIFIED last status line proves the lane");
    assert.match(result.stderr, /LANE-STATUS: .* at .*lane\.md:\d+\. Fix: /);
  });
}

const ACCEPTED_STATUSES = {
  "a bare status line": "# lane\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n",
  "a status line with a note": "# lane\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED (see Skipped for the checks scoped out)\n",
  "a status line ending in a sentence": "# lane\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED. Head 522cd415.\n",
  "an unverified round followed by a verified round": "# lane\n\n## Round 1\n\nStatus: DONE-UNVERIFIED (gate not run)\n\n## Round 2\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n",
  "a legacy DONE-VERIFIED heading": "# lane\n\n## DONE-VERIFIED\n\nExecuted 12 tests\n",
  "a bold status label": "# lane\n\nExecuted 12 tests\n\n**Status:** DONE-VERIFIED\n",
  "a bold status word with the colon outside": "# lane\n\nExecuted 12 tests\n\n**Status**: DONE-VERIFIED\n",
  "a lowercase status label": "# lane\n\nExecuted 12 tests\n\n- status: DONE-VERIFIED\n",
  "the marker in backticks": "# lane\n\nExecuted 12 tests\n\nStatus: `DONE-VERIFIED`\n",
  "CRLF line ends": "# lane\r\n\r\nExecuted 12 tests\r\n\r\nStatus: DONE-VERIFIED\r\n",
  "an example status line in a code block before the verified round": "# lane\n\nWrite this line:\n\n```\nStatus: FAILED\n```\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n",
};
for (const [name, text] of Object.entries(ACCEPTED_STATUSES)) {
  test(`verify-report accepts a lane report with ${name}`, (t) => {
    const result = verifyLaneReport(t, text);
    assert.equal(result.status, 0, result.stderr);
  });
}
