const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { REVIEWER, AUTHOR, stampReport, withAttack, copyPath, laneReport, checkerPath, hooksPath, gitEnv, git, run, makeRepo, commit, record, receiptDir } = require("./review-receipt.fixture.js");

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
  fs.writeFileSync(
    path.join(repo, "report.md"),
    "# review\n\nI looked at the diff.\n\nIt seems fine to me.\n\nNo blockers noticed.\n"
  );
  assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--allow-non-head"]).status, 0);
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

test("record and verify-report pass a lane report that ends with the lane status line", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const lane = laneReport(repo, head, 12);

  stampReport(repo, head);
  const recorded = run(repo, ["record", "--range", `${base}..${head}`, "--reviewer", REVIEWER, "--author", AUTHOR, "--verdict", "APPROVE",
    "--report", path.join(repo, "report.md"), "--evidence", lane]);
  assert.equal(recorded.status, 0, recorded.stderr);
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  assert.equal(receipt.laneReportPath, lane);
  assert.equal(receipt.laneStatus, `Lane-Status: DONE-VERIFIED head=${head} executed=12`);

  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /lane report .* carries DONE-VERIFIED: executed=12/);
});

test("verify-report refuses a lane report whose status line changed after the receipt was recorded", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`).status, 0);
  fs.appendFileSync(copyPath(repo, head, "laneReportSha256"), "\n## Round 2\n\nStatus: FAILED\n");

  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "a lane report copy changed after the record must not pass");
  assert.match(result.stderr, /REPORT-COPY: the store copy .* of lane report .* no longer has sha256 [0-9a-f]{64}, so it changed after the review/);
});

// A receipt without laneStatus can come from before the Lane-Status line or from an old copy of the script, and
// the receipt cannot tell which. Only the receipts frozen in scripts/review/legacy-receipts.txt (file name and sha256)
// keep the old check; any other one is refused.
const DOWNGRADED_LANE_REPORT = "# lane\n```\nDONE-VERIFIED\nExecuted 3 tests\n```\nRound 2: FAILED, 0 tests ran\n";

// A receipt that old has no report copies either, and reads its paths only when its head is in the history of
// LEGACY_BEFORE (lib/report-store.sh). Only real history has such a head, so the fixture borrows this checkout's objects
// and writes a receipt, as an old script did, for the pin commit itself.
function legacyReceipt(t, fields = {}) {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), `${here}\n`);
  const pin = fs.readFileSync(path.join(__dirname, "lib", "report-store.sh"), "utf8").match(/^LEGACY_BEFORE=([0-9a-f]{40})$/m)[1];
  const head = git(repo, "rev-parse", pin);
  const base = git(repo, "rev-parse", `${head}^`);
  stampReport(repo, head);
  const receipt = { baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: REVIEWER, author: AUTHOR, kind: "independent",
    verdict: "APPROVE", reportPath: path.join(repo, "report.md"), laneReportPath: laneReport(repo, head), recordedAt: new Date().toISOString(), ...fields };
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  const file = path.join(receiptDir(repo), `${head}.json`);
  fs.writeFileSync(file, JSON.stringify(receipt, null, 2));
  return { repo, head, file, lane: receipt.laneReportPath };
}

const recordWithoutLaneStatus = (t) => legacyReceipt(t);

test("verify-report refuses a receipt without laneStatus that is not in the frozen legacy list", (t) => {
  const { repo, head, lane } = recordWithoutLaneStatus(t);
  fs.writeFileSync(lane, DOWNGRADED_LANE_REPORT);
  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "an old script's receipt must not fall back to the substring check");
  assert.match(result.stderr, /RECEIPT-LEGACY: .* has no laneStatus and is not in .*legacy-receipts\.txt.* at .*\.json:1\. Fix: record again with the current script/);
});

// A copy of scripts/review (and the one verify file it reads) whose legacy list the test may extend.
function scriptCopy(t) {
  const root = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "parentodo-review-script-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const scripts = path.join(path.dirname(checkerPath), "..");
  fs.cpSync(path.join(scripts, "review"), path.join(root, "scripts", "review"), { recursive: true });
  fs.mkdirSync(path.join(root, "scripts", "verify"), { recursive: true });
  fs.copyFileSync(path.join(scripts, "verify", "check-split-equivalence.js"), path.join(root, "scripts", "verify", "check-split-equivalence.js"));
  return path.join(root, "scripts", "review", "review-receipt.sh");
}

const sha256 = (file) => require("node:crypto").createHash("sha256").update(fs.readFileSync(file)).digest("hex");

// Rewrites the legacy list of a script copy: its entries, then "freeze-pin <pin>" (the dev/build tip at the freeze; null
// leaves the line out) and the extra entry.
function freezeAt(script, pin, entry) {
  const list = path.join(path.dirname(script), "legacy-receipts.txt");
  const kept = fs.readFileSync(list, "utf8").split("\n").filter((line) => line && !line.startsWith("freeze-pin "));
  fs.writeFileSync(list, `${[...kept, ...(pin ? [`freeze-pin ${pin}`] : []), ...(entry ? [entry] : [])].join("\n")}\n`);
}

// Review r4 finding 1: the list froze b6d16cb2, the unlanded head of the incident, so its report kept the substring
// check. Only a head already in dev/build at the freeze keeps it.
test("a frozen receipt whose head was not in dev/build at the freeze is refused", (t) => {
  const { repo, head, file, lane } = recordWithoutLaneStatus(t);
  const base = git(repo, "rev-parse", `${head}^`);
  const script = scriptCopy(t);
  const verify = () => spawnSync("bash", [script, "verify-report", head], { cwd: repo, encoding: "utf8", env: gitEnv() });
  fs.writeFileSync(lane, "Status: DONE-UNVERIFIED (not DONE-VERIFIED). --phase unit failed 12 of 1790 tests\nExecuted 1790 tests\n## Round 2\nStatus: FAILED\n");

  freezeAt(script, base, `${path.basename(file)} ${sha256(file)}`);
  const result = verify();
  assert.notEqual(result.status, 0, "an unlanded head must not keep the substring check");
  assert.match(result.stderr, /RECEIPT-LEGACY: .*\.json names head [0-9a-f]{40}, which was not in dev\/build at the freeze \(freeze-pin [0-9a-f]{40} in .*legacy-receipts\.txt\), .* at .*\.json:1\. Fix: record again with the current script/);

  freezeAt(script, null, null);
  assert.match(verify().stderr, /RECEIPT-LEGACY: .*freeze-pin missing/, "a list without its freeze-pin line freezes nothing");
});

test("a receipt frozen in the legacy list keeps the old lane report check, and only with its recorded bytes", (t) => {
  const { repo, head, file, lane } = recordWithoutLaneStatus(t);
  const script = scriptCopy(t);
  freezeAt(script, head, `${path.basename(file)} ${sha256(file)}`);
  const verify = () => spawnSync("bash", [script, "verify-report", head], { cwd: repo, encoding: "utf8", env: gitEnv() });

  fs.writeFileSync(lane, "# lane\n\n## DONE-VERIFIED\n\nExecuted 12 tests\n");
  const result = verify();
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /carries DONE-VERIFIED: Executed 12 tests/);

  fs.writeFileSync(lane, "# lane\n\n## DONE-VERIFIED\n\nExecuted 0 tests\n");
  assert.match(verify().stderr, /N>0/);

  fs.writeFileSync(lane, "# lane\n\n## DONE-VERIFIED\n\nExecuted 12 tests\n");
  fs.appendFileSync(file, "\n");
  assert.match(verify().stderr, /RECEIPT-LEGACY: /, "a frozen receipt whose bytes changed is no longer the frozen one");
});

const LEGACY_LIST = path.join(path.dirname(checkerPath), "legacy-receipts.txt");
const legacyLines = () => fs.readFileSync(LEGACY_LIST, "utf8").split("\n").filter((line) => line && !line.startsWith("#"));

test("the frozen legacy list holds one freeze-pin line and well-formed entries", () => {
  const lines = legacyLines();
  assert.equal(lines.filter((line) => /^freeze-pin [0-9a-f]{40}$/.test(line)).length, 1);
  const entries = lines.filter((line) => !line.startsWith("freeze-pin "));
  assert.ok(entries.length > 0);
  for (const line of entries) assert.match(line, /^[0-9a-f]{40}\.json [0-9a-f]{64}$/);
});

test("every receipt in the frozen legacy list names a head already in dev/build at the freeze-pin", () => {
  const pin = legacyLines().find((line) => line.startsWith("freeze-pin "))?.slice("freeze-pin ".length);
  assert.ok(pin, "the list has no freeze-pin line");
  const landed = new Set(git(__dirname, "rev-list", pin).split("\n"));
  const late = legacyLines().filter((line) => !line.startsWith("freeze-pin ")).map((line) => line.slice(0, 40)).filter((sha) => !landed.has(sha));
  assert.deepEqual(late, [], "these heads were not in dev/build at the freeze; their receipts must be recorded again");
});

// Review r4 finding 2: awk takes an operand like x=y.md as an assignment and then reads stdin.
test("record and verify-report read a lane report named like an awk assignment from the file, not from stdin", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), "/x=y.md\n");
  fs.writeFileSync(path.join(repo, "x=y.md"), `Lane-Status: DONE-VERIFIED head=${head} executed=4\nRound 2: FAILED\n`);
  const stdin = `Lane-Status: DONE-VERIFIED head=${head} executed=4\n`;
  const receiptSh = path.join(__dirname, "review-receipt.sh");
  const refused = /LANE-STATUS: the last line of x=y\.md is "Round 2: FAILED", not the lane status line/;
  stampReport(repo, head);
  const recorded = spawnSync("bash", [receiptSh, "record", "--range", `${base}..${head}`, "--reviewer", REVIEWER, "--author", AUTHOR,
    "--evidence", "x=y.md", "--verdict", "APPROVE", "--report", path.join(repo, "report.md")], { cwd: repo, encoding: "utf8", env: gitEnv(), input: stdin });
  assert.notEqual(recorded.status, 0, "the line on stdin must not stand in for the file");
  assert.match(recorded.stderr, refused);

  // verify-report reads a path only for a receipt from before the report copies.
  const old = legacyReceipt(t);
  old.receipt = JSON.parse(fs.readFileSync(old.file, "utf8"));
  fs.writeFileSync(path.join(old.repo, "x=y.md"), `Lane-Status: DONE-VERIFIED head=${old.head} executed=4\nRound 2: FAILED\n`);
  fs.writeFileSync(old.file, JSON.stringify({ ...old.receipt, laneReportPath: "x=y.md", laneStatus: `Lane-Status: DONE-VERIFIED head=${old.head} executed=4` }, null, 2));
  const verified = spawnSync("bash", [receiptSh, "verify-report", old.head], { cwd: old.repo, encoding: "utf8", env: gitEnv(),
    input: `Lane-Status: DONE-VERIFIED head=${old.head} executed=4\n` });
  assert.notEqual(verified.status, 0);
  assert.match(verified.stderr, refused);
});

// Review r5 finding 1: grep took a review report named -v as its invert option and read stdin.
test("verify-report reads a review report named like an option from the file, not from stdin", (t) => {
  const receiptSh = path.join(__dirname, "review-receipt.sh");
  const recordWith = (name, body) => {
    const repo = makeRepo(t);
    const base = git(repo, "rev-parse", "HEAD");
    const head = commit(repo, `work ${name}`);
    fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), `/${name}\n`);
    fs.writeFileSync(path.join(repo, name), body);
    stampReport(repo, head, path.join(repo, name));
    const recorded = spawnSync("bash", [receiptSh, "record", "--range", `${base}..${head}`, "--reviewer", REVIEWER, "--author", AUTHOR,
      "--evidence", laneReport(repo, head), "--verdict", "APPROVE", "--report", name], { cwd: repo, encoding: "utf8", env: gitEnv() });
    assert.equal(recorded.status, 0, recorded.stderr);
    return (input) => spawnSync("bash", [receiptSh, "verify-report", head], { cwd: repo, encoding: "utf8", env: gitEnv(), input });
  };
  const noApproval = recordWith("-v", "# review\n\nplain line one\nplain line two\nplain line three\n");
  const refused = noApproval("hello\n");
  assert.notEqual(refused.status, 0, "a line on stdin must not stand in for the approval in the report");
  assert.match(refused.stderr, /-v carries no approval line/);

  const valid = recordWith("-e.md", "# independent review\n\n- recommendation: APPROVE\n\nline four\nline five\n");
  const passed = valid("");
  assert.equal(passed.status, 0, passed.stderr);
  assert.match(passed.stdout, /review report -e\.md covers/);
});

test("verify-report warns but passes for a frozen legacy receipt with no laneReportPath", (t) => {
  // Legacy means the receipt head landed on dev/build before HARDENED_SINCE. Only real history has such a head, so
  // the fixture borrows this checkout's objects and points a receipt at the parent of the pin.
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), `${here}\n`);
  const rules = fs.readFileSync(path.join(__dirname, "lib", "report-rules.sh"), "utf8");
  const pin = rules.match(/^HARDENED_SINCE=([0-9a-f]{40})$/m)[1];
  const head = git(repo, "rev-parse", `${pin}^`);
  const base = git(repo, "rev-parse", `${head}^`);
  git(repo, "branch", "dev/build", pin);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "independent-reviewer", verdict: "APPROVE",
    reportPath: path.join(repo, "report.md"), recordedAt: new Date().toISOString(),
  }, null, 2));
  assert.match(run(repo, ["verify-report", head]).stderr, /RECEIPT-LEGACY: /, "only a frozen legacy receipt may skip the lane report");

  const file = path.join(receiptDir(repo), `${head}.json`);
  const script = scriptCopy(t);
  const sha = require("node:crypto").createHash("sha256").update(fs.readFileSync(file)).digest("hex");
  fs.appendFileSync(path.join(path.dirname(script), "legacy-receipts.txt"), `${path.basename(file)} ${sha}\n`);
  const result = spawnSync("bash", [script, "verify-report", head], { cwd: repo, encoding: "utf8", env: gitEnv() });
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

// Records an APPROVE receipt with a lane report built from text(head, base).
function recordLaneReport(t, text) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const lane = path.join(repo, "lane.md");
  fs.writeFileSync(lane, withAttack(head, text(head, base)));
  stampReport(repo, head);
  const recorded = run(repo, ["record", "--range", `${base}..${head}`, "--reviewer", REVIEWER, "--author", AUTHOR, "--verdict", "APPROVE",
    "--report", path.join(repo, "report.md"), "--evidence", lane]);
  return { repo, head, recorded };
}

const L = (head) => `Lane-Status: DONE-VERIFIED head=${head} executed=12`;
// Every bypass the two reviews of the markdown status rule found (review-receipt-status-line.md and -r2.md), plus the
// format edges. The receipt reads only the last non-empty line, so each of these is refused.
const REFUSED_LANE_REPORTS = {
  "the incident status": () => "# lane\n\nExecuted 12 tests\n\nStatus: DONE-UNVERIFIED (not DONE-VERIFIED). The unit phase failed.\n",
  "an old status line with a count": () => "# lane\n\nExecuted 12 tests\n\nStatus: DONE-VERIFIED\n",
  "a legacy DONE-VERIFIED heading": () => "# lane\n\n## DONE-VERIFIED\n\nExecuted 12 tests\n",
  "a later round with no status line": (h) => `# lane\n\n${L(h)}\n\n## Round 2\n\nExecuted 3 tests\n`,
  "a later round with a bold status label": (h) => `${L(h)}\n\n## Round 2\n\n**Status**: DONE-UNVERIFIED\n`,
  "a later round with a lowercase status label": (h) => `${L(h)}\n\nstatus: DONE-UNVERIFIED (gate failed)\n`,
  "a later round with a space before the colon": (h) => `${L(h)}\n\nStatus : FAILED\n`,
  "a later round with a DONE-UNVERIFIED heading and a note": (h) => `${L(h)}\n\n## DONE-UNVERIFIED (gate failed)\n`,
  "a later round with a DONE-NOT-VERIFIED marker": (h) => `${L(h)}\n\n**DONE-NOT-VERIFIED**\n`,
  "a later round with an underscore status label": (h) => `${L(h)}\n\n_Status_: FAILED\n`,
  "a later round with a plus bullet": (h) => `${L(h)}\n\n+ Status: FAILED\n`,
  "a later round with a numbered status": (h) => `${L(h)}\n\n1. Status: FAILED\n`,
  "a later round with a parenthesised status label": (h) => `${L(h)}\n\nStatus (round 2): FAILED\n`,
  "a later round with CRLF line ends": (h) => `${L(h)}\n\nstatus: FAILED\n`.replace(/\n/g, "\r\n"),
  "the line inside a backtick fence": (h) => `Status: FAILED\n\n\`\`\`\n${L(h)}\n\`\`\`\n`,
  "the line behind a tilde line inside a backtick fence": (h) => `Status: FAILED\n\n\`\`\`\n~~~\n${L(h)}\n\`\`\`\n`,
  "the line behind an info-string line inside a fence": (h) => `Status: FAILED\n\n\`\`\`\n\`\`\`bash\n${L(h)}\n\`\`\`\n`,
  "the line inside a four-backtick fence": (h) => `Status: FAILED\n\n\`\`\`\`\n\`\`\`\n${L(h)}\n\`\`\`\`\n`,
  "a later round inside an unclosed fence": (h) => `${L(h)}\n\n~~~\nStatus: FAILED\n`,
  "the line inside a multi-line HTML comment": (h) => `Status: DONE-UNVERIFIED (gate failed)\n\n<!--\n${L(h)}\n-->\n`,
  "the line inside a one-line HTML comment": (h) => `Status: FAILED\n\n<!-- ${L(h)} -->\n`,
  "the line in a quote": (h) => `Status: FAILED\n\n> ${L(h)}\n`,
  "the line indented by four spaces": (h) => `Status: FAILED\n\n    ${L(h)}\n`,
  "the line indented by a tab": (h) => `Status: FAILED\n\n\t${L(h)}\n`,
  "the line as a list item": (h) => `- ${L(h)}\n`,
  "the line in bold": (h) => `**${L(h)}**\n`,
  "a note after the line": (h) => `${L(h)} (see notes)\n`,
  "a trailing space": (h) => `${L(h)} \n`,
  "a lowercase label": (h) => `${L(h).replace("Lane-Status", "lane-status")}\n`,
  "an unverified status in the line": (h) => `Lane-Status: DONE-UNVERIFIED head=${h} executed=12\n`,
  "a count of zero, the count of an earlier round above it": (h) => `Executed 12 tests\n\nLane-Status: DONE-VERIFIED head=${h} executed=0\n`,
  "no count": (h) => `Lane-Status: DONE-VERIFIED head=${h}\n`,
  "a short head": (h) => `Lane-Status: DONE-VERIFIED head=${h.slice(0, 12)} executed=12\n`,
  "an uppercase head": (h) => `Lane-Status: DONE-VERIFIED head=${h.toUpperCase()} executed=12\n`,
  "the head of another commit": (h, base) => `Lane-Status: DONE-VERIFIED head=${base} executed=12\n`,
  "an empty file": () => "",
  "CRLF line ends": (h) => `# lane\r\n\r\n${L(h)}\r\n`,
  "a CR inside the line": (h) => `${L(h).replace(" executed", "\r executed")}\n`,
  "CR-only line ends": (h) => `# lane\r${L(h)}\r`,
  "a NUL that starts a later round": (h) => `${L(h)}\n\x00Round 2: FAILED\n`,
  "a NUL inside the last line": (h) => `${L(h)}\x00 FAILED\n`,
  "a vertical tab line after the line": (h) => `${L(h)}\n\x0b\n`,
  "a form feed line after the line": (h) => `${L(h)}\n\f\n`,
  "an escape byte above the line": (h) => `\x1b[31m red\n${L(h)}\n`,
  "a DEL byte above the line": (h) => `x\x7f\n${L(h)}\n`,
  "a lone 0xFF byte": (h) => Buffer.concat([Buffer.from([0xff, 0x0a]), Buffer.from(`${L(h)}\n`)]),
  "a truncated three-byte sequence": (h) => Buffer.concat([Buffer.from([0xe2, 0x82, 0x0a]), Buffer.from(`${L(h)}\n`)]),
  "an overlong encoding": (h) => Buffer.concat([Buffer.from([0xc0, 0xaf, 0x0a]), Buffer.from(`${L(h)}\n`)]),
  "an encoded surrogate": (h) => Buffer.concat([Buffer.from([0xed, 0xa0, 0x80, 0x0a]), Buffer.from(`${L(h)}\n`)]),
};
for (const [name, text] of Object.entries(REFUSED_LANE_REPORTS)) {
  test(`record refuses a lane report with ${name}`, (t) => {
    const { repo, recorded } = recordLaneReport(t, text);
    assert.notEqual(recorded.status, 0, "only an exact lane status line for this head proves the lane");
    assert.match(recorded.stderr, /LANE-STATUS: .* at .*lane\.md:\d+\. Fix: .*"Lane-Status: DONE-VERIFIED head=[0-9a-f]{40} executed=<N>"/);
    assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt may be written");
  });
}

const ACCEPTED_LANE_REPORTS = {
  "only the line": (h) => `${L(h)}\n`,
  "earlier rounds of any status above the line": (h) => `# lane\n\n## Round 1\n\nStatus: FAILED\n\n## Round 2\n\n${L(h)}\n`,
  "blank lines after the line": (h) => `# lane\n\n${L(h)}\n\n  \n`,
  "Korean text, a tab and a four-byte character above the line": (h) => `# 레인\tok 🚀\n\n${L(h)}\n`,
  "no newline at the end": (h) => `# lane\n\n${L(h)}`,
};
for (const [name, text] of Object.entries(ACCEPTED_LANE_REPORTS)) {
  test(`record and verify-report accept a lane report with ${name}`, (t) => {
    const { repo, head, recorded } = recordLaneReport(t, text);
    assert.equal(recorded.status, 0, recorded.stderr);
    const result = run(repo, ["verify-report", head]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /carries DONE-VERIFIED: executed=12/);
  });
}
