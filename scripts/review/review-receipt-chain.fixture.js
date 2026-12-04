const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { REVIEWER, AUTHOR, git, run, commit, commitFiles, mergeThroughHook, checkRange, outputOf, integrationRepo, sh, laneReport, hooksPath, gitEnv } =
  require("./review-receipt.fixture.js");

const ok = (r) => assert.equal(r.status, 0, outputOf(r));

// Each link gets its own review report, the way separate reviews of stacked lanes do. Reports live under .git so the
// worktree stays clean for record.
function reportFor(repo, head) {
  const file = path.join(repo, ".git", `review-${head.slice(0, 12)}.md`);
  fs.writeFileSync(file, `# review\n\n- recommendation: APPROVE\n\nReviewed head: ${head} Reviewer: ${REVIEWER}\n\n✔ 4 tests passed\n`);
  return file;
}

function link(repo, range, { self = false, verdict = "APPROVE", report } = {}) {
  const head = git(repo, "rev-parse", range.slice(range.lastIndexOf("..") + 2));
  const who = self ? ["--self", "--reviewer", "lane-1"] : ["--reviewer", REVIEWER, "--author", AUTHOR, "--evidence", laneReport(repo, head)];
  return run(repo, ["record", "--range", range, ...who, "--verdict", verdict, "--report", report || reportFor(repo, head), "--allow-non-head"]);
}

// dev/build D0 -> lane: a (code, independent D0..a), b (code, independent a..b), c (docs, self b..c); dev/build moves.
function stack(t, { train = false } = {}) {
  const repo = integrationRepo(t, "dev/build");
  const d0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const a = commitFiles(repo, "A code", { "functions/src/a.js": "1\n" });
  ok(link(repo, `${d0}..${a}`));
  const b = commitFiles(repo, "B code", { "functions/src/b.js": "1\n" });
  ok(link(repo, `${a}..${b}`));
  const c = commitFiles(repo, "C docs", { "docs/c.md": "# c\n" });
  ok(link(repo, `${b}..${c}`, { self: true }));
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "dev/build moved");
  if (train) {
    git(repo, "checkout", "-q", "-b", "fix/k");
    commit(repo, "train work");
  }
  return { repo, d0, a, b, c };
}

function landsEverywhere(repo, branch) {
  const before = git(repo, "rev-parse", "HEAD");
  const hook = mergeThroughHook(repo, branch);
  ok(hook);
  ok(checkRange(repo, `${before}..HEAD`));
  return hook;
}

function refusedEverywhere(repo, branch, reason) {
  const before = git(repo, "rev-parse", "HEAD");
  const hook = mergeThroughHook(repo, branch);
  assert.notEqual(hook.status, 0, "merge hook must refuse");
  assert.match(outputOf(hook), reason);
  sh(repo, "merge", "--abort");
  ok(sh(repo, "-c", "core.hooksPath=/dev/null", "merge", "--no-ff", "-m", `merge ${branch}`, branch));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0, "range check must refuse");
  assert.match(outputOf(range), reason);
}

// Merge lane into dev/build through the hook after pick rewrites the index, then commit it without the hook and run
// range mode on it: both must refuse for reason.
function pickRefusedEverywhere(repo, branch, pick, reason) {
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);
  sh(repo, "merge", "--no-commit", "--no-ff", branch);
  pick(repo);
  const hook = sh(repo, "commit", "-m", `merge ${branch}`);
  assert.notEqual(hook.status, 0, outputOf(hook));
  assert.match(outputOf(hook), reason);
  ok(sh(repo, "commit", "--no-verify", "-m", `merge ${branch}`));
  const range = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(range.status, 0, outputOf(range));
  assert.match(outputOf(range), reason);
}

const nohook = (repo, ...args) => ok(sh(repo, "-c", "core.hooksPath=/dev/null", ...args));
const bashIn = (repo, script) => ok(spawnSync("bash", ["-c", script], { cwd: repo, encoding: "utf8", env: gitEnv() }));

module.exports = { ok, reportFor, link, stack, landsEverywhere, refusedEverywhere, pickRefusedEverywhere, nohook, bashIn };
