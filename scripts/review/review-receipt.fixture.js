const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const crypto = require("node:crypto");
const { spawnSync } = require("node:child_process");

const scriptPath = path.join(__dirname, "review-receipt.sh");
const checkerPath = path.join(__dirname, "check-review-receipts.sh");
const hooksPath = path.join(__dirname, "..", "build", "git-hooks");

// Claude Code keeps a subagent's transcript under its config dir; the tests give record a config dir of their own.
const CONFIG_DIR = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-claude-config-"));
process.on("exit", () => fs.rmSync(CONFIG_DIR, { recursive: true, force: true }));
const briefPath = path.join(__dirname, "prereview-brief.md");

function gitEnv(extra = {}) {
  return {
    ...process.env,
    CLAUDE_CONFIG_DIR: CONFIG_DIR,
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
  fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), "/report.md\n/lane.md\n/lane-*.md\n");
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

const attackerOf = (head) => `agent:claude:atk${head.slice(0, 12)}`;

// What the author pastes into the attacker prompt, as review-receipt.sh prereview-brief prints it.
function attackPrompt(head) {
  const brief = fs.readFileSync(briefPath, "utf8");
  return `prereview-brief: ${crypto.createHash("sha256").update(brief).digest("hex")}\n\n${brief}\nHead: ${head}\n`;
}

// Code Mode hands a subagent its prompt inside a wrapper: a block with what the user typed, then the computed task
// with every line indented by two spaces.
function codeModePrompt(task, typed = "attack the lane") {
  const indent = (text) => text.replace(/\n$/, "").split("\n").map((line) => `  ${line}`).join("\n");
  return `[Code Mode — what the user asked] The user typed the request below. It is background: do only the computed task that follows it.\n${indent(typed)}\n\n[Workflow harness — computed task] The harness indents every line of the computed text. The computed task text follows:\n${indent(task)}`;
}

// The transcript Claude Code leaves for a subagent: agent-<id>.jsonl and agent-<id>.meta.json under the config dir.
function writeTranscript(id, head, { prompt = attackPrompt(head), config = CONFIG_DIR, session = "session-1" } = {}) {
  const short = id.split(":")[2];
  const dir = path.join(config, "projects", "-tmp-repo", session, "subagents");
  fs.mkdirSync(dir, { recursive: true });
  const line = (type, content) => JSON.stringify({ agentId: short, isSidechain: true, type, message: { role: type, content } });
  const file = path.join(dir, `agent-${short}.jsonl`);
  fs.writeFileSync(file, `${line("user", prompt)}\n${line("assistant", [{ type: "text", text: "tried it" }])}\n`);
  fs.writeFileSync(path.join(dir, `agent-${short}.meta.json`), JSON.stringify({ pickedEffortModel: "test model" }));
  return file;
}

// The lane report section that proves the attack, and the transcripts of its attackers.
// The playbook the author read: a file under the temp config dir, and a Read of it in the author's main session transcript.
const PLAYBOOK = path.join(CONFIG_DIR, "plugins", "pstack", "skills", "poteto-mode", "playbooks", "feature.md");
function playbookLine() {
  fs.mkdirSync(path.dirname(PLAYBOOK), { recursive: true });
  fs.writeFileSync(PLAYBOOK, "# feature\n1. do the work\n");
  return `Playbook: ${PLAYBOOK} steps 1-4 done`;
}
// The author's main session transcript with a Read tool_use of a file, as Claude Code writes it.
function writeSession(author, file = PLAYBOOK, config = CONFIG_DIR) {
  const dir = path.join(config, "projects", "-tmp-repo");
  fs.mkdirSync(dir, { recursive: true });
  const entry = { type: "assistant", isSidechain: false, message: { role: "assistant", content: [{ type: "tool_use", id: "toolu_1", name: "Read", input: { file_path: file } }] } };
  fs.writeFileSync(path.join(dir, `${author.split(":")[2]}.jsonl`), JSON.stringify(entry) + "\n");
}

function attackSection(head, ids = [attackerOf(head)], { tried = "missing, edited and partial files", proved = "none" } = {}) {
  ids.forEach((id) => writeTranscript(id, head));
  return [playbookLine(), "", "## Pre-review attack", `Head: ${head}`, ...ids.map((id) => `Attacker: ${id} (model test-model)`), `Tried: ${tried}`, `Proved: ${proved}`, ""].join("\n");
}

// Puts the section in front of the lane status line of a lane report text.
function withAttack(head, text, ids) {
  if (typeof text !== "string" || !/^Lane-Status:/m.test(text)) return text;
  const at = text.lastIndexOf("Lane-Status:");
  return `${text.slice(0, at)}${attackSection(head, ids)}\n${text.slice(at)}`;
}

// Appends the attack section to a report that is also the lane report, as a self receipt needs.
function addAttack(repo, rev, report = path.join(repo, "report.md")) {
  const resolved = spawnSync("git", ["rev-parse", "--verify", "--quiet", `${rev}^{commit}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  if (resolved.status !== 0 || !fs.existsSync(report)) return;
  const head = resolved.stdout.trim();
  fs.appendFileSync(report, `\n${attackSection(head)}`);
}

// The lane report a record passes as --evidence: it ends with the lane status line for the recorded head, after the
// pre-review attack section. A head that does not resolve keeps report.md, so the tests of a bad range still reach the
// check they aim at.
function laneReport(repo, rev, executed = 4, { attack = true, ids } = {}) {
  const resolved = spawnSync("git", ["rev-parse", "--verify", "--quiet", `${rev}^{commit}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  if (resolved.status !== 0) return path.join(repo, "report.md");
  const head = resolved.stdout.trim();
  const file = path.join(repo, `lane-${head.slice(0, 12)}.md`);
  const section = attack ? `${attackSection(head, ids)}\n` : "";
  fs.writeFileSync(file, `# lane\n\n${section}Lane-Status: DONE-VERIFIED head=${head} executed=${executed}\n`);
  return file;
}

function record(repo, range, verdict = "APPROVE", extra = []) {
  const report = path.join(repo, "report.md");
  const head = range.slice(range.lastIndexOf("..") + 2);
  stampReport(repo, head);
  if (extra.includes("--self")) addAttack(repo, head);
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

// Puts a copy of a report in the receipt store the way record does and returns its sha256, for a receipt written by hand.
function storeCopy(repo, file) {
  const bytes = fs.readFileSync(file);
  const sha = require("node:crypto").createHash("sha256").update(bytes).digest("hex");
  fs.mkdirSync(path.join(receiptDir(repo), "reports"), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), "reports", `${sha}.md`), bytes);
  return sha;
}

// The store copy a recorded receipt names under key (reportSha256 or laneReportSha256).
function copyPath(repo, head, key = "reportSha256") {
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  return path.join(receiptDir(repo), "reports", `${receipt[key]}.md`);
}

function forgeSelf(repo, base, head, verdict = "APPROVE") {
  stampReport(repo, head);
  addAttack(repo, head);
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

const checkRange = (repo, range) => spawnSync("bash", [checkerPath, range], { cwd: repo, encoding: "utf8", env: gitEnv() });
const outputOf = (result) => `${result.stdout}${result.stderr}`;

function integrationRepo(t, integration) {
  const repo = makeRepo(t);
  if (integration !== "main") git(repo, "checkout", "-q", "-b", integration);
  return repo;
}

module.exports = { codeModePrompt, PLAYBOOK, playbookLine, writeSession, attackerOf, attackPrompt, writeTranscript, attackSection, withAttack, addAttack, CONFIG_DIR, briefPath, REVIEWER, AUTHOR, stampReport, storeCopy, copyPath, laneReport, scriptPath, checkerPath, hooksPath, gitEnv, git, run, makeRepo, commit, record, receiptDir, commitFiles, scenario, recordSelf, forgeSelf, swiftTests, jsTests, assertSelfAccepted, assertSelfRefused, A_SWIFT, mergeThroughHook, botScenario, sh, checkRange, outputOf, integrationRepo };
