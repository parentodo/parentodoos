const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { setLockOfThisMac, anchorEntryPoint } = require("../build/lib/lock-fixture");

const scriptPath = path.join(__dirname, "review-receipt.sh");
const checkerPath = path.join(__dirname, "check-review-receipts.sh");
const hooksPath = path.join(__dirname, "..", "build", "git-hooks");
const { putTool } = require("../verify/risk-tier.fixture.js");
const lockLib = path.join(__dirname, "..", "build", "lib", "flock-unit.sh");

function gitEnv(extra = {}) {
  return {
    ...process.env,
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "Receipt Test",
    GIT_AUTHOR_EMAIL: "receipt@example.test",
    GIT_COMMITTER_NAME: "Receipt Test",
    GIT_COMMITTER_EMAIL: "receipt@example.test",
    // A gate row runs its checks with a clean environment and no editor: "git merge --continue" there must take the
    // recorded message instead of waiting for one.
    GIT_EDITOR: "true",
    GIT_SEQUENCE_EDITOR: "true",
    // These fixtures conclude landings on main; the branch policy admits a commit there only from the landing tool.
    PARENTODO_LANDING: "1",
    ...extra,
  };
}

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", env: gitEnv() });
  assert.equal(result.status, 0, `git ${args.join(" ")} failed: ${result.stderr}`);
  return result.stdout.trim();
}

function run(cwd, args, extraEnv = {}) {
  return spawnSync("bash", [scriptPath, ...args], { cwd, encoding: "utf8", env: gitEnv(extraEnv) });
}

const REVIEWER = "agent:test:reviewer-1";
const AUTHOR = "agent:test:author-1";

// A report has to name the commit it covers and its reviewer. The fixture report is untracked and ignored, so
// stamping it leaves the worktree clean for record.
function stampReport(repo, rev, report = path.join(repo, "report.md")) {
  const resolved = spawnSync("git", ["rev-parse", "--verify", "--quiet", `${rev}^{commit}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  if (resolved.status !== 0 || !fs.existsSync(report)) return;
  const line = `Reviewed head: ${resolved.stdout.trim()} Reviewer: ${REVIEWER}`;
  if (!fs.readFileSync(report, "utf8").includes(line)) fs.appendFileSync(report, `${line}\n`);
}

function makeRepo(t) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-review-receipt-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  git(repo, "init", "-q", "-b", "main");
  fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), "/report.md\n/lane.md\n/lane-*.md\n");
  fs.writeFileSync(
    path.join(repo, "report.md"),
    "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\n✔ Test run with 4 tests in 1 suite passed after 0.200 seconds.\n"
  );
  putTool(repo);
  commit(repo, "base");
  return repo;
}

// Fixture commits build history; they are not the commits under test, and a temp repo is a main checkout, where
// the pre-commit hook takes docs and tests only. Commits under test go through sh() and the hooks.
const SETUP_COMMIT = ["-c", "core.hooksPath=/dev/null", "commit", "-q"];

let commitCount = 0;
function commit(repo, message) {
  commitCount += 1;
  fs.writeFileSync(path.join(repo, `work-${commitCount}.txt`), `${message}\n`);
  git(repo, "add", "-A");
  git(repo, ...SETUP_COMMIT, "-m", message);
  return git(repo, "rev-parse", "HEAD");
}

// The lane report a record passes as --evidence: it ends with the lane status line for the recorded head. A head that
// does not resolve keeps report.md, so the tests of a bad range still reach the check they aim at.
function laneReport(repo, rev, executed = 4) {
  const resolved = spawnSync("git", ["rev-parse", "--verify", "--quiet", `${rev}^{commit}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  if (resolved.status !== 0) return path.join(repo, "report.md");
  const head = resolved.stdout.trim();
  const file = path.join(repo, `lane-${head.slice(0, 12)}.md`);
  fs.writeFileSync(file, `# lane\n\nLane-Status: DONE-VERIFIED head=${head} executed=${executed}\n`);
  return file;
}

function record(repo, range, verdict = "APPROVE", extra = []) {
  const report = path.join(repo, "report.md");
  const head = range.slice(range.lastIndexOf("..") + 2);
  stampReport(repo, head);
  const who = extra.includes("--self") ? ["--reviewer", "lane-1"] : ["--reviewer", REVIEWER, "--author", AUTHOR, "--evidence", laneReport(repo, head)];
  return run(repo, ["record", "--range", range, ...who, "--verdict", verdict, "--report", report, ...extra]);
}

function receiptDir(repo) {
  return path.join(git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir"), "parentodo-review-receipts");
}

function commitFiles(repo, message, files) {
  for (const [file, content] of Object.entries(files)) {
    const target = path.join(repo, file);
    if (content === null) {
      fs.rmSync(target, { force: true });
      continue;
    }
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, content);
  }
  git(repo, "add", "-A");
  git(repo, ...SETUP_COMMIT, "-m", message);
  return git(repo, "rev-parse", "HEAD");
}

function scenario(t, setup, change) {
  const repo = makeRepo(t);
  if (setup) commitFiles(repo, "setup", setup);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "change", change);
  return { repo, base, head };
}

const recordSelf = (repo, range, extra = []) => record(repo, range, "APPROVE", ["--self", ...extra]);

function storeCopy(repo, file) {
  const bytes = fs.readFileSync(file);
  const sha = require("node:crypto").createHash("sha256").update(bytes).digest("hex");
  fs.mkdirSync(path.join(receiptDir(repo), "reports"), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), "reports", `${sha}.md`), bytes);
  return sha;
}

function copyPath(repo, head, key = "reportSha256") {
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  return path.join(receiptDir(repo), "reports", `${receipt[key]}.md`);
}

function forgeSelf(repo, base, head, verdict = "APPROVE") {
  stampReport(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  const reportPath = path.join(repo, "report.md");
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.self.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "lane-1", kind: "self",
    verdict, reportPath, reportSha256: storeCopy(repo, reportPath), recordedAt: new Date().toISOString(),
  }));
}

const swiftTests = (...names) =>
  ["import Testing", "struct SomeTests {", ...names.flatMap((n) => [`    @Test("${n}")`, `    func ${n}() {`, "    }"]), "}", ""].join("\n");
const jsTests = (...titles) => `${titles.map((title) => `test("${title}", () => {});`).join("\n")}\n`;

function assertSelfAccepted({ repo, base, head }) {
  const recorded = recordSelf(repo, `${base}..${head}`);
  assert.equal(recorded.status, 0, recorded.stderr);
  const verified = run(repo, ["verify", "--base", base, head]);
  assert.equal(verified.status, 0, verified.stderr);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
}

function assertSelfRefused({ repo, base, head }, offender) {
  const recorded = recordSelf(repo, `${base}..${head}`);
  assert.notEqual(recorded.status, 0, "record --self must refuse an ineligible range");
  assert.match(recorded.stderr, /independent receipt is required/);
  if (offender) assert.ok(recorded.stderr.includes(offender), `${offender} missing from: ${recorded.stderr}`);
  assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt file may be written");

  forgeSelf(repo, base, head);
  const verified = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(verified.status, 0, "verify must refuse a forged self receipt");
  assert.match(verified.stderr, /independent receipt is required/);
  const reported = run(repo, ["verify-report", head]);
  assert.notEqual(reported.status, 0, "verify-report must refuse a forged self receipt");
}

const A_SWIFT = "parentodo-ios/ParentodoTests/ATests.swift";

function mergeThroughHook(repo, branch) {
  git(repo, "config", "core.hooksPath", hooksPath);
  return spawnSync("git", ["merge", "--no-ff", "-m", `merge ${branch}`, branch], { cwd: repo, encoding: "utf8", env: gitEnv() });
}

function botScenario(t, botFiles) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "origin-dev");
  const bot = commitFiles(repo, "bot: weekly report", botFiles);
  git(repo, "checkout", "-q", "main");
  commit(repo, "local work");
  return { repo, base, bot };
}

function sh(repo, ...args) {
  return spawnSync("git", args, { cwd: repo, encoding: "utf8", env: gitEnv() });
}

function landCopiesRule(repo, line = "dev/build") {
  const env = gitEnv({ GIT_INDEX_FILE: path.join(git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir"), "copies-rule-index") });
  const plumb = (args, input) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env, input });
    assert.equal(result.status, 0, `git ${args.join(" ")} failed: ${result.stderr}`);
    return result.stdout.trim();
  };
  const before = git(repo, "rev-parse", `refs/heads/${line}`);
  plumb(["read-tree", before]);
  const toolRoot = path.join(__dirname, "..", "..");
  const added = spawnSync("git", ["--git-dir", git(repo, "rev-parse", "--absolute-git-dir"), "--work-tree", toolRoot, "add", "scripts/review"], { cwd: toolRoot, encoding: "utf8", env });
  assert.equal(added.status, 0, added.stderr);
  const tree = plumb(["write-tree"]);
  const lane = plumb(["commit-tree", tree, "-p", before, "-m", "keep report copies"]);
  const landing = plumb(["commit-tree", tree, "-p", before, "-p", lane, "-m", "Merge the report copies"]);
  git(repo, "update-ref", `refs/heads/${line}`, landing);
  if (sh(repo, "symbolic-ref", "-q", "HEAD").stdout.trim() === `refs/heads/${line}`) git(repo, "reset", "-q", "--hard");
  return { before, lane, landing };
}
const legacyBefore = (repo) => run(repo, ["legacy-before"]);

const checkRange = (repo, range, extraEnv = {}) => spawnSync("bash", [checkerPath, range], { cwd: repo, encoding: "utf8", env: gitEnv(extraEnv) });
const outputOf = (result) => `${result.stdout}${result.stderr}`;

function integrationRepo(t, integration) {
  const repo = makeRepo(t);
  if (integration !== "main") git(repo, "checkout", "-q", "-b", integration);
  return repo;
}

function prePushTree(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-hooks-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const hooks = path.join(dir, "build", "git-hooks");
  fs.mkdirSync(hooks, { recursive: true });
  fs.mkdirSync(path.join(dir, "build", "lib"), { recursive: true });
  fs.mkdirSync(path.join(dir, "verify", "lib"), { recursive: true });
  const sourcedByHooks = fs.readdirSync(hooksPath).filter((name) => name.endsWith(".sh"));
  for (const hook of ["pre-push", "post-merge", ...sourcedByHooks]) fs.copyFileSync(path.join(hooksPath, hook), path.join(hooks, hook));
  // pre-push sources the lock unit and asks gate-hold-check before it runs a check. Both are the tree's own, so no
  // push of this fixture reads the lock of this Mac or counts a merge gate that runs outside it. clean_env and its
  // table restarts each hook once with the caller environment dropped, and check-inputs is sourced after that.
  for (const lib of ["flock-unit.sh", "gate-hold-check.sh", "clean-env.sh", "clean-env.allow", "check-inputs.sh"]) fs.copyFileSync(path.join(hooksPath, "..", "lib", lib), path.join(dir, "build", "lib", lib));
  setLockOfThisMac(path.join(dir, "build", "lib", "flock-unit.sh"), path.join(dir, "this-mac.lock"));
  anchorEntryPoint(path.join(dir, "build", "lib", "gate-hold-check.sh"), dir);
  fs.copyFileSync(path.join(__dirname, "..", "verify", "lib", "gate-stamp.js"), path.join(dir, "verify", "lib", "gate-stamp.js"));
  fs.writeFileSync(path.join(dir, "verify", "run-checks.sh"), "#!/bin/sh\nexit 0\n", { mode: 0o755 });
  fs.writeFileSync(path.join(dir, "verify", "lib", "changed-paths.js"), "\n");
  fs.symlinkSync(__dirname, path.join(dir, "review"));
  return hooks;
}

// A push under the dev/build lock of a test, as every real push runs: pre-push refuses one that does not hold it.
function pushUnderLock(t, repo, args) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-lock-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const hooks = prePushTree(t);
  const script = '. "$0"; lock_take push "pre-push in review-receipt tests" && exec git -c core.hooksPath="$1" push "${@:2}"';
  return spawnSync("bash", ["-c", script, lockLib, hooks, ...args], { cwd: repo, encoding: "utf8", env: gitEnv({ PARENTODO_DEV_LOCK_PATH: path.join(dir, "dev-build.lock") }) });
}

module.exports = { REVIEWER, AUTHOR, stampReport, storeCopy, copyPath, laneReport, scriptPath, checkerPath, hooksPath, gitEnv, git, run, makeRepo, commit, record, receiptDir, commitFiles, scenario, recordSelf, forgeSelf, swiftTests, jsTests, assertSelfAccepted, assertSelfRefused, A_SWIFT, mergeThroughHook, botScenario, sh, checkRange, outputOf, integrationRepo, prePushTree, pushUnderLock, landCopiesRule, legacyBefore };
