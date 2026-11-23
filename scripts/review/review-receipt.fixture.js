const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const crypto = require("node:crypto");
const { spawnSync } = require("node:child_process");

const scriptPath = path.join(__dirname, "review-receipt.sh");
const checkerPath = path.join(__dirname, "check-review-receipts.sh");
const hooksPath = path.join(__dirname, "..", "build", "git-hooks");

function gitEnv(extra = {}) {
  return {
    ...process.env,
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "Receipt Test",
    GIT_AUTHOR_EMAIL: "receipt@example.test",
    GIT_COMMITTER_NAME: "Receipt Test",
    GIT_COMMITTER_EMAIL: "receipt@example.test",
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
  fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), "/report.md\n/lane.md\n");
  fs.writeFileSync(
    path.join(repo, "report.md"),
    "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\n✔ Test run with 4 tests in 1 suite passed after 0.200 seconds.\n"
  );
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

function record(repo, range, verdict = "APPROVE", extra = []) {
  const report = path.join(repo, "report.md");
  stampReport(repo, range.slice(range.lastIndexOf("..") + 2));
  const who = extra.includes("--self") ? ["--reviewer", "lane-1"] : ["--reviewer", REVIEWER, "--author", AUTHOR, "--evidence", report];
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

function forgeSelf(repo, base, head, verdict = "APPROVE") {
  stampReport(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.self.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "lane-1", kind: "self",
    verdict, reportPath: path.join(repo, "report.md"), recordedAt: new Date().toISOString(),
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

const checkRange = (repo, range) => spawnSync("bash", [checkerPath, range], { cwd: repo, encoding: "utf8", env: gitEnv() });
const outputOf = (result) => `${result.stdout}${result.stderr}`;

// A copy of scripts/ whose grandfathered receipt list starts empty, for a receipt without a format that has to count.
// grandfather(file) lists the receipt as it is now; run and merge use the copy's script and hooks.
function grandfatheredScripts(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-review-scripts-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const root = path.join(dir, "scripts");
  fs.cpSync(path.join(__dirname, ".."), root, { recursive: true, filter: (src) => path.basename(src) !== "node_modules" });
  const list = path.join(root, "review", "grandfathered-receipts.txt");
  fs.writeFileSync(list, "");
  const script = path.join(root, "review", "review-receipt.sh");
  return {
    grandfather(file) {
      const digest = crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
      fs.appendFileSync(list, `${path.basename(file, ".json")} ${digest}\n`);
    },
    run: (cwd, args) => spawnSync("bash", [script, ...args], { cwd, encoding: "utf8", env: gitEnv() }),
    merge(repo, branch) {
      git(repo, "config", "core.hooksPath", path.join(root, "build", "git-hooks"));
      return spawnSync("git", ["merge", "--no-ff", "-m", `merge ${branch}`, branch], { cwd: repo, encoding: "utf8", env: gitEnv() });
    },
  };
}

function integrationRepo(t, integration) {
  const repo = makeRepo(t);
  if (integration !== "main") git(repo, "checkout", "-q", "-b", integration);
  return repo;
}

module.exports = { REVIEWER, AUTHOR, stampReport, scriptPath, checkerPath, hooksPath, gitEnv, git, run, makeRepo, commit, record, receiptDir, commitFiles, scenario, recordSelf, forgeSelf, swiftTests, jsTests, assertSelfAccepted, assertSelfRefused, A_SWIFT, mergeThroughHook, botScenario, sh, checkRange, outputOf, integrationRepo, grandfatheredScripts };
