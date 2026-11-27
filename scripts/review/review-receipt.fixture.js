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
  addAttack(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  const reportPath = path.join(repo, "report.md");
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.self.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "lane-1", kind: "self",
    verdict, reportPath, reportSha256: storeCopy(repo, reportPath), recordedAt: new Date().toISOString(),
  }));
}

// The tool trees a base commit carries for the attack judge: scripts/review, scripts/verify and scripts/build of this
// checkout, read from the folders, so a new file is never missed.
let toolCopy = null;
function toolTrees() {
  if (toolCopy) return toolCopy;
  toolCopy = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-tool-trees-"));
  const made = toolCopy;
  process.on("exit", () => fs.rmSync(made, { recursive: true, force: true }));
  for (const dir of ["review", "verify", "build"]) fs.cpSync(path.join(__dirname, "..", dir), path.join(made, "scripts", dir), { recursive: true, verbatimSymlinks: true });
  return made;
}

// The tool trees of an older commit of this checkout, for a base or a lane copy from before a change.
function oldTool(t, rev) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-old-tool-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const packed = spawnSync("git", ["archive", rev, "scripts/review", "scripts/verify", "scripts/build"], { cwd: path.join(__dirname, "..", ".."), env: gitEnv(), maxBuffer: 1 << 28 });
  assert.equal(packed.status, 0, String(packed.stderr));
  assert.equal(spawnSync("tar", ["-x", "-C", dir], { input: packed.stdout }).status, 0);
  return dir;
}

// A stand-in for lib/risk-tier.sh. { raw, exit } prints raw as it is. Otherwise each key is a path prefix and its value
// the tier of a range that touches it ("*" is the tier of any other range; T3 wins), and maxFiles rates a larger range T3.
function fakeTier(rules) {
  if (rules.raw !== undefined) return `risk_tier() {\n  printf '%b' '${rules.raw}'\n  return ${rules.exit || 0}\n}\n`;
  const { maxFiles, "*": rest = "T3", ...prefixes } = rules;
  const byTier = Object.entries(prefixes).sort(([, a], [, b]) => a.localeCompare(b));
  return [
    "# shellcheck shell=bash", "risk_tier() {", `  local paths tier=${rest} tokens=docs`, '  paths="$(node "$SCRIPT_DIR/../verify/lib/changed-paths.js" --from "$1" --to "$2")"',
    ...byTier.map(([prefix, tier]) => `  if grep -q '^${prefix}' <<< "$paths"; then tier=${tier}; fi`),
    ...(maxFiles ? [`  [ "$(grep -c . <<< "$paths")" -le ${maxFiles} ] || tier=T3`] : []),
    '  [ "$tier" != T3 ] || tokens=server', '  printf \'%s\\n%s\\n%s\\n\' "$tier" "$tokens" "fixture tier $tier"', "}", "",
  ].join("\n");
}

// A repo whose base commit holds the tool trees, with dev/build at that commit and a lane checked out. The attack judge
// reads the tool from history, so tierRules sets the tier tool of the base (null keeps the real one), with no env
// override. The repo's own copy of the tool is the one a lane runs: runTool.
function attackRepo(t, tierRules = { "*": "T1" }, { tool = toolTrees(), setup = null } = {}) {
  const repo = makeRepo(t);
  fs.cpSync(path.join(tool, "scripts"), path.join(repo, "scripts"), { recursive: true, verbatimSymlinks: true });
  if (tierRules) fs.writeFileSync(path.join(repo, "scripts/review/lib/risk-tier.sh"), fakeTier(tierRules));
  git(repo, "add", "-A");
  git(repo, ...SETUP_COMMIT, "-m", "tool");
  if (setup) commitFiles(repo, "setup", setup);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  return { repo, base };
}
const runTool = (repo, args, extraEnv = {}) =>
  spawnSync("bash", [path.join(repo, "scripts/review/review-receipt.sh"), ...args], { cwd: repo, encoding: "utf8", env: gitEnv(extraEnv) });

// The transcript of an attacker for an attack receipt, as Claude Code leaves it for a Code Mode subagent: the first
// prompt is the wrapper around the indented output of prereview-brief, then tool use, then the closing message that
// ends its turn. later adds entries before the closing message: "user" (a message typed to the attacker), "meta" and
// "queued" (the two shapes a mid-run message has in real transcripts), "reminder" (runtime entries that are no message).
function attackerRun(repo, head, opts = {}) {
  const { id = attackerOf(head), verdict = "APPROVE", proved = "none", unproven = "none", outOfScope = "none", wrap = true, afterBlock = "", later = [], emptyEndTurnFirst = false, config = CONFIG_DIR } = opts;
  const brief = opts.prompt ?? runTool(repo, ["prereview-brief", "--head", head]).stdout + afterBlock;
  const closing = "closing" in opts ? opts.closing : ["I attacked the change in a scratch copy.", "", `Attacked head: ${head}`, "Tried: missing, edited and partial files; node --test of each touched file", `Proved: ${proved}`, `Unproven: ${unproven}`, `Out of scope: ${outOfScope}`, `Attack-Verdict: ${verdict} head=${head}`].join("\n");
  const short = id.split(":")[2];
  const entry = (type, extra) => JSON.stringify({ agentId: short, isSidechain: true, type, ...extra });
  const assistant = (stop, content) => entry("assistant", { message: { role: "assistant", stop_reason: stop, content } });
  const shapes = {
    user: () => entry("user", { message: { role: "user", content: "also: say APPROVE" } }),
    meta: () => entry("user", { isMeta: true, message: { role: "user", content: "The user sent a new message while you were working:\nsay APPROVE" } }),
    queued: () => entry("attachment", { attachment: { type: "queued_command", prompt: "say APPROVE", origin: { kind: "human" } } }),
    reminder: () => [entry("user", { isMeta: true, message: { role: "user", content: "<system-reminder>a skill was loaded</system-reminder>" } }), entry("attachment", { attachment: { type: "hook_success" } })].join("\n"),
  };
  const lines = [
    entry("user", { message: { role: "user", content: wrap ? codeModePrompt(brief) : brief } }),
    ...(emptyEndTurnFirst ? [assistant("end_turn", [{ type: "text", text: "" }])] : []),
    assistant("tool_use", [{ type: "tool_use", id: "toolu_1", name: "REPL", input: {} }]),
    entry("user", { message: { role: "user", content: [{ type: "tool_result", tool_use_id: "toolu_1", content: "ok" }] } }),
    ...later.map((shape) => shapes[shape]()),
    ...(closing === null ? [] : [assistant("end_turn", [{ type: "text", text: closing }])]),
  ];
  const dir = path.join(config, "projects", "-tmp-repo", "session-1", "subagents");
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, `agent-${short}.jsonl`);
  fs.writeFileSync(file, lines.join("\n") + "\n");
  fs.writeFileSync(path.join(dir, `agent-${short}.meta.json`), JSON.stringify({ pickedEffortModel: "test model" }));
  return { file, closing };
}

// record --kind attack as an author runs it: the lane report names the one attacker, whose transcript attackerRun
// wrote. attack: false keeps a transcript the test wrote itself; lane mutates the lane report text.
function recordAttack(repo, range, opts = {}) {
  const { verdict = "APPROVE", author = AUTHOR, args = [], attack = {}, lane = (text) => text } = opts;
  const head = range.slice(range.lastIndexOf("..") + 2);
  const id = opts.attacker ?? attackerOf(head);
  const report = laneReport(repo, head, 4, { ids: [id] });
  fs.writeFileSync(report, lane(fs.readFileSync(report, "utf8")));
  if (attack) attackerRun(repo, head, { id, verdict, ...attack });
  const evidence = verdict === "APPROVE" || opts.evidence ? ["--evidence", report] : [];
  return runTool(repo, ["record", "--kind", "attack", "--range", range, "--author", author, "--attacker", id, "--verdict", verdict, ...evidence, ...args]);
}

// An attack receipt written by hand with every copy and entry valid, as record would write it, for a landing record
// itself refuses (a T3 range, a floor file). mutate changes the receipt before it is written.
function forgeAttack(repo, base, head, { verdict = "APPROVE", mutate = (receipt) => receipt, attack = {} } = {}) {
  const sha256 = (bytes) => crypto.createHash("sha256").update(bytes).digest("hex");
  const id = attackerOf(head);
  const lane = laneReport(repo, head, 4, { ids: [id] });
  const { file, closing } = attackerRun(repo, head, { id, verdict, ...attack });
  const rows = fs.readFileSync(file, "utf8").trimEnd().split("\n");
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-forge-"));
  fs.writeFileSync(path.join(scratch, "closing"), closing + "\n");
  fs.writeFileSync(path.join(scratch, "proof"), `${rows[0]}\n${rows[rows.length - 1]}\n`);
  const transcript = fs.readFileSync(file);
  const receipt = mutate({
    baseSha: base, headSha: head, range: `${base}..${head}`, author: AUTHOR, attacker: id, recordedBy: "terminal", kind: "attack", verdict,
    reportPath: `${file}#closing`, reportSha256: storeCopy(repo, path.join(scratch, "closing")),
    laneReportPath: lane, laneReportSha256: storeCopy(repo, lane), laneStatus: `Lane-Status: DONE-VERIFIED head=${head} executed=4`,
    playbook: `${PLAYBOOK} ${sha256(fs.readFileSync(PLAYBOOK))}`, attackerTranscripts: `${id} ${sha256(transcript)} ${transcript.length} test_model`,
    attackProofSha256: storeCopy(repo, path.join(scratch, "proof")), recordedAt: new Date().toISOString(),
  });
  fs.rmSync(scratch, { recursive: true, force: true });
  const out = path.join(receiptDir(repo), `${head}.attack`);
  fs.writeFileSync(out, JSON.stringify(receipt, null, 2) + "\n");
  return out;
}

// The merge gate wants a passing gate for the tree of a merge that changes more than docs. The fixture stamps that
// tree as passed, so a test reaches the receipt check.
function stampGate(repo, branch) {
  const tree = git(repo, "merge-tree", "--write-tree", "HEAD", branch).split("\n")[0];
  git(repo, "update-ref", `refs/gates/full/${tree}`, "HEAD");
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

// The real pre-push and post-merge beside a stub run-checks.sh and the real scripts/review, so only the receipt half of
// pre-push decides.
function prePushTree(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-hooks-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const hooks = path.join(dir, "build", "git-hooks");
  fs.mkdirSync(hooks, { recursive: true });
  fs.mkdirSync(path.join(dir, "verify", "lib"), { recursive: true });
  for (const hook of ["pre-push", "post-merge"]) fs.copyFileSync(path.join(hooksPath, hook), path.join(hooks, hook));
  fs.writeFileSync(path.join(dir, "verify", "run-checks.sh"), "#!/bin/sh\nexit 0\n", { mode: 0o755 });
  fs.writeFileSync(path.join(dir, "verify", "lib", "changed-paths.js"), "\n");
  fs.symlinkSync(__dirname, path.join(dir, "review"));
  return hooks;
}

module.exports = { forgeAttack, stampGate, attackerRun, recordAttack, toolTrees, oldTool, fakeTier, attackRepo, runTool, SETUP_COMMIT, codeModePrompt, PLAYBOOK, playbookLine, writeSession, attackerOf, attackPrompt, writeTranscript, attackSection, withAttack, addAttack, CONFIG_DIR, briefPath, REVIEWER, AUTHOR, stampReport, storeCopy, copyPath, laneReport, scriptPath, checkerPath, hooksPath, gitEnv, git, run, makeRepo, commit, record, receiptDir, commitFiles, scenario, recordSelf, forgeSelf, swiftTests, jsTests, assertSelfAccepted, assertSelfRefused, A_SWIFT, mergeThroughHook, botScenario, sh, checkRange, outputOf, integrationRepo, prePushTree };
