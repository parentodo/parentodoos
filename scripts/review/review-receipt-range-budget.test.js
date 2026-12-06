const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { git, commit, commitFiles, record, receiptDir, checkerPath, gitEnv, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// The range check resets PATH (clean-env.sh), so a git shim on PATH never runs. GIT_TRACE survives it (GIT_* passes in
// hook scope) and logs one line per git process it starts, the same count a PATH shim makes.
function countedCheck(t, repo, args) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-range-trace-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const trace = path.join(dir, "trace.log");
  const result = spawnSync("bash", [checkerPath, ...args], { cwd: repo, encoding: "utf8", env: gitEnv({ GIT_TRACE: trace }) });
  const calls = fs.existsSync(trace) ? fs.readFileSync(trace, "utf8").split("\n").filter((line) => /trace: (built-in|exec): git/.test(line)) : [];
  return { result, calls: calls.length };
}

const HOOKLESS = ["-c", "core.hooksPath=/dev/null"];

// dev/build with three receipted code lanes landed, then three code lanes landed with no receipt.
function landings(t) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const lanes = [];
  for (let i = 1; i <= 6; i += 1) {
    git(repo, "checkout", "-q", "-b", `lane-${i}`, start);
    const head = commitFiles(repo, `lane ${i}`, { [`functions/src/lane-${i}.js`]: `module.exports = ${i};\n` });
    if (i <= 3) assert.equal(record(repo, `${start}..${head}`).status, 0);
    lanes.push(head);
  }
  git(repo, "checkout", "-q", "dev/build");
  const merges = lanes.map((_, i) => {
    git(repo, ...HOOKLESS, "merge", "-q", "--no-ff", "-m", `merge lane-${i + 1}`, `lane-${i + 1}`);
    return git(repo, "rev-parse", "HEAD");
  });
  return { repo, start, covered: `${start}..${merges[2]}`, missing: `${merges[2]}..${merges[5]}`, unreceipted: merges.slice(3) };
}

// Receipts of side commits no landing reaches: a larger store must not cost a git call per receipt.
function unrelatedReceipts(repo, count) {
  const tip = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "--orphan", "side");
  let base = commit(repo, "side root");
  for (let i = 0; i < count; i += 1) {
    const head = commit(repo, `side ${i}`);
    fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), `${JSON.stringify({
      baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "agent:test:other", author: "agent:test:other-author",
      kind: "independent", verdict: "APPROVE", reportPath: path.join(repo, "report.md"),
    }, null, 2)}\n`);
    base = head;
  }
  git(repo, "checkout", "-q", "dev/build");
  assert.equal(git(repo, "rev-parse", "HEAD"), tip);
}

const short = (sha) => sha.slice(0, 12);

test("a range whose landings all have receipts stays inside its git-call budget", (t) => {
  const { repo, covered } = landings(t);
  const { result, calls } = countedCheck(t, repo, [covered]);
  assert.equal(result.status, 0, outputOf(result));
  assert.match(result.stdout, /all 3 landings in .* are covered/);
  t.diagnostic(`git calls: ${calls}`);
  assert.ok(calls <= 94, `the covered range made ${calls} git calls, budget ${94}`);
});

test("a range of landings without receipts stays inside its git-call budget, by default and with --explain", (t) => {
  const { repo, missing, unreceipted } = landings(t);
  const first = countedCheck(t, repo, [missing]);
  assert.equal(first.result.status, 1, outputOf(first.result));
  assert.ok(first.result.stderr.includes(`check-review-receipts: ${short(unreceipted[0])} merge lane-4`), first.result.stderr);
  assert.match(first.result.stderr, /range does not cover [0-9a-f]{40}: receipt [0-9a-f]{40}\.\.[0-9a-f]{40} stops before it/);
  assert.ok(!first.result.stderr.includes(short(unreceipted[1])), "the default check stops at the first failing landing");
  t.diagnostic(`git calls: ${first.calls} by default`);
  assert.ok(first.calls <= 36, `the default check made ${first.calls} git calls, budget ${36}`);

  const all = countedCheck(t, repo, ["--explain", missing]);
  assert.equal(all.result.status, 1, outputOf(all.result));
  for (const sha of unreceipted) assert.ok(all.result.stderr.includes(short(sha)), `${short(sha)} missing from: ${all.result.stderr}`);
  assert.match(all.result.stderr, /3 of 3 landings have no covering APPROVE receipt/);
  t.diagnostic(`git calls: ${all.calls} with --explain`);
  assert.ok(all.calls <= 88, `--explain made ${all.calls} git calls, budget ${88}`);
});

test("forty more receipts in the store add no git call to either range", (t) => {
  const { repo, covered, missing } = landings(t);
  const before = [countedCheck(t, repo, [covered]), countedCheck(t, repo, [missing])];
  unrelatedReceipts(repo, 40);
  const after = [countedCheck(t, repo, [covered]), countedCheck(t, repo, [missing])];
  assert.equal(after[0].result.status, 0, outputOf(after[0].result));
  assert.equal(after[1].result.status, 1, outputOf(after[1].result));
  t.diagnostic(`git calls before: ${before.map((r) => r.calls)}, after: ${after.map((r) => r.calls)}`);
  for (const [i, r] of after.entries()) assert.ok(r.calls <= before[i].calls, `git calls grew with the receipt store: ${before[i].calls} to ${r.calls}`);
});
