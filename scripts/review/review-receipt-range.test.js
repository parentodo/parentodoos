const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { gitEnv, git, run, commit, receiptDir, commitFiles, recordSelf, checkRange, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// --- range mode follows the written rule: receipts for merges and pulled Docs Bot commits, not direct docs commits ---

const short = (sha) => sha.slice(0, 12);

function docsBotCommit(repo, files) {
  for (const [file, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
  }
  git(repo, "add", "-A");
  const env = gitEnv({ GIT_AUTHOR_NAME: "Parentodo Docs Bot", GIT_AUTHOR_EMAIL: "bot@parentodo.local" });
  const committed = spawnSync("git", ["commit", "-q", "-m", "docs: weekly report"], { cwd: repo, encoding: "utf8", env });
  assert.equal(committed.status, 0, committed.stderr);
  return git(repo, "rev-parse", "HEAD");
}

test("range mode passes a direct docs commit on dev/build without a receipt", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  commitFiles(repo, "docs(x): direct", { "docs/direct.md": "# d\n" });
  commitFiles(repo, "test(x): direct", { "scripts/review/x.test.js": 'test("x", () => {});\n' });
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
});

test("range mode refuses a direct code commit on dev/build without a receipt", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const direct = commitFiles(repo, "feat(x): direct", { "docs/direct.md": "# d\n", "functions/src/a.js": "module.exports = 1;\n" });
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.notEqual(checked.status, 0, "a direct code commit needs a receipt");
  assert.ok(outputOf(checked).includes(short(direct)), outputOf(checked));
});

test("range mode refuses a direct docs commit outside the self allow list", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const agents = commitFiles(repo, "docs(agents): direct", { "docs/agents/domain.md": "# d\n" });
  const policy = commitFiles(repo, "docs: direct AGENTS.md", { "docs/AGENTS.md": "# a\n" });
  commitFiles(repo, "test(x): add", { "scripts/review/x.test.js": 'test("x", () => {});\n' });
  const dropped = commitFiles(repo, "test(x): drop", { "scripts/review/x.test.js": "\n" });
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.notEqual(checked.status, 0);
  for (const sha of [agents, policy, dropped]) assert.ok(outputOf(checked).includes(short(sha)), `${short(sha)} missing from: ${outputOf(checked)}`);
});

test("range mode refuses a Docs Bot commit without a receipt and passes it with a self receipt", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const bot = docsBotCommit(repo, { "docs/newsletter/weekly.md": "# weekly\n" });
  const refused = checkRange(repo, `${start}..HEAD`);
  assert.notEqual(refused.status, 0, "a pulled Docs Bot commit needs a self receipt");
  assert.ok(outputOf(refused).includes(short(bot)), outputOf(refused));

  assert.equal(recordSelf(repo, `${start}..${bot}`, ["--allow-non-head"]).status, 0);
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
});

// The puller's self receipt takes the report format written in review-receipts.md; the test reads it from there, so
// the documented format is the one that passes.
test("a Docs Bot pull report in the documented format records, passes verify-report and range mode", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const bot = docsBotCommit(repo, { "docs/newsletter/weekly.md": "# weekly\n" });
  const doc = fs.readFileSync(path.join(__dirname, "..", "..", "docs", "policies", "operations", "review-receipts.md"), "utf8");
  const block = doc.match(/^```\n(# Docs Bot pull: [\s\S]*?)^```$/m);
  assert.ok(block, "review-receipts.md has no Docs Bot pull report block");
  const filled = block[1].replaceAll("<bot head SHA>", bot).replaceAll("<merge-base SHA>", start)
    .replaceAll("<봇 커밋이 바꾼 docs 경로>", "docs/newsletter/weekly.md");
  assert.doesNotMatch(filled, /<[^>]*>/, "every placeholder of the documented format is filled");
  const report = path.join(repo, "report.md");
  const args = ["record", "--self", "--allow-non-head", "--range", `${start}..${bot}`, "--reviewer", "docs-pull", "--verdict", "APPROVE", "--report", report];

  fs.writeFileSync(report, filled.replace(/^Status: DONE-VERIFIED\n/m, ""));
  const refused = run(repo, args);
  assert.notEqual(refused.status, 0, "a pull report without the status line must not be recorded");
  assert.match(refused.stderr, /LANE-STATUS: the lane report has no status line/);

  fs.writeFileSync(report, filled);
  const recorded = run(repo, args);
  assert.equal(recorded.status, 0, recorded.stderr);
  const reported = run(repo, ["verify-report", bot]);
  assert.equal(reported.status, 0, reported.stderr);
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
});

// --- the covering-receipt fast path never accepts what the full scan refuses ---

test("verify refuses when a corrupt receipt sits next to a covering one", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const other = commit(repo, "other lane");
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${base}..${head}`).status, 0);
  // An unclosed quote: the full scan reads no baseSha and calls the receipt malformed.
  fs.writeFileSync(path.join(receiptDir(repo), `${other}.json`),
    `{\n  "baseSha": "${base},\n  "headSha": "${other}",\n  "kind": "independent",\n  "verdict": "APPROVE",\n  "reportPath": "${path.join(repo, "report.md")}"\n}\n`);
  const verified = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(verified.status, 0, `fast path accepted past a corrupt receipt: ${outputOf(verified)}`);
  assert.match(verified.stderr, /malformed receipt/);
});

