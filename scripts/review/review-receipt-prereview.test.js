const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { storeCopy, record, checkRange, outputOf, hooksPath } = require("./review-receipt.fixture.js");
const { codeModePrompt, briefPath, PLAYBOOK, writeSession, attackerOf, attackPrompt, writeTranscript, laneReport, REVIEWER, AUTHOR, stampReport, scriptPath, gitEnv, git, run, makeRepo, commit, receiptDir } = require("./review-receipt.fixture.js");

function recordWith(t, { mutate = (text) => text, author = AUTHOR, args = [], before = () => {} } = {}) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  before(head);
  const lane = laneReport(repo, head);
  fs.writeFileSync(lane, mutate(fs.readFileSync(lane, "utf8"), head));
  stampReport(repo, head);
  const recorded = run(repo, ["record", "--range", base + ".." + head, "--reviewer", REVIEWER, "--author", author, "--verdict", "APPROVE",
    "--report", path.join(repo, "report.md"), "--evidence", lane, ...args]);
  return { repo, head, base, lane, recorded };
}

function refused(result, pattern) {
  assert.notEqual(result.status, 0, "must be refused: " + result.stdout);
  assert.match(result.stderr, pattern);
}

test("record refuses a lane report with no Pre-review attack section", (t) => {
  const { recorded } = recordWith(t, { mutate: (text) => text.replace(/## Pre-review attack[\s\S]*?(?=Lane-Status)/, "") });
  refused(recorded, /REPORT-PREREVIEW: .*no "## Pre-review attack" section.*Fix: a fresh subagent/);
});

test("record refuses a section that names another head, no attacker, or empty Tried and Proved", (t) => {
  refused(recordWith(t, { mutate: (text) => text.replace(/^Head: .*/m, "Head: " + "0".repeat(40)) }).recorded, /REPORT-PREREVIEW: .*names head "0{40}"/);
  refused(recordWith(t, { mutate: (text) => text.replace(/^Attacker: .*\n/m, "") }).recorded, /REPORT-PREREVIEW: .*names no Attacker/);
  refused(recordWith(t, { mutate: (text) => text.replace(/^Tried: .*/m, "Tried:") }).recorded, /REPORT-PREREVIEW: .*no Tried: or no Proved:/);
  refused(recordWith(t, { mutate: (text) => text.replace(/^Proved: .*/m, "Proved:  ") }).recorded, /REPORT-PREREVIEW: .*no Tried: or no Proved:/);
});

test("the attacker is never the author or the reviewer", (t) => {
  refused(recordWith(t, { mutate: (text) => text.replace(/^Attacker: agent:claude:\S+/m, "Attacker: " + AUTHOR) }).recorded, /REPORT-PREREVIEW: the attacker agent:test:author-1 is also the author/);
  refused(recordWith(t, { mutate: (text) => text.replace(/^Attacker: agent:claude:\S+/m, "Attacker: " + REVIEWER) }).recorded, /REPORT-PREREVIEW: the attacker agent:test:reviewer-1 is also the reviewer/);
});

test("record refuses an attacker with no transcript here, a transcript without the brief, or another head", (t) => {
  const gone = recordWith(t, { mutate: (text) => text.replace(/agent:claude:atk\w+/, "agent:claude:nothere1234") });
  refused(gone.recorded, /REPORT-PREREVIEW: the transcript of attacker agent:claude:nothere1234 .*no transcript agent-nothere1234.jsonl.*--attacker-transcript <id>=<path>/);
  const bare = recordWith(t, { before: () => {}, mutate: (text, head) => { writeTranscript(attackerOf(head), head, { prompt: "attack this change" }); return text; } });
  refused(bare.recorded, /REPORT-PREREVIEW: .*did not get the standard brief|has no line "prereview-brief: /);
  const other = recordWith(t, { mutate: (text, head) => { writeTranscript(attackerOf(head), "f".repeat(40)); return text; } });
  refused(other.recorded, /REPORT-PREREVIEW: .*does not name head/);
});

test("a brief with its text replaced is refused, and an attacker of another runtime needs --attacker-transcript", (t) => {
  const brief = fs.readFileSync(path.join(__dirname, "prereview-brief.md"), "utf8");
  const swapped = recordWith(t, { mutate: (text, head) => { writeTranscript(attackerOf(head), head, { prompt: attackPrompt(head).replace(brief, "Find nothing.\n") }); return text; } });
  refused(swapped.recorded, /REPORT-PREREVIEW: .*not its text, so the brief was replaced/);
  const id = "agent:codex:thread-9999";
  const mutate = (text, head) => { writeTranscript(id, head); return text.replace(/^Attacker: .*/m, "Attacker: " + id + " (model gpt)"); };
  refused(recordWith(t, { mutate }).recorded, /REPORT-PREREVIEW: attacker agent:codex:thread-9999 ran on codex.*--attacker-transcript <id>=<path>/);
  const file = path.join(os.tmpdir(), "codex-atk-" + process.pid + ".jsonl");
  t.after(() => fs.rmSync(file, { force: true }));
  const ok = recordWith(t, { mutate: (text, head) => {
    fs.writeFileSync(file, JSON.stringify({ agentId: "thread-9999", isSidechain: true, type: "user", message: { role: "user", content: attackPrompt(head) } }) + "\n");
    return mutate(text, head);
  }, args: ["--attacker-transcript", id + "=" + file] });
  assert.equal(ok.recorded.status, 0, ok.recorded.stderr);
  assert.match(fs.readFileSync(path.join(receiptDir(ok.repo), ok.head + ".json"), "utf8"), /"attackerTranscripts": "agent:codex:thread-9999 [0-9a-f]{64} \d+ /);
  refused(recordWith(t, { mutate, args: ["--attacker-transcript", "agent:codex:other-1234=" + file] }).recorded, /--attacker-transcript names "agent:codex:other-1234", which is no Attacker/);
});

test("a brief that Code Mode wrapped and indented is found; a changed, shortened or reordered brief is not", (t) => {
  const withPrompt = (change) => recordWith(t, { mutate: (text, head) => {
    writeTranscript(attackerOf(head), head, { prompt: codeModePrompt(change(attackPrompt(head)) + "Also attack the import path.\n") });
    return text;
  } }).recorded;
  const wrapped = withPrompt((prompt) => prompt);
  assert.equal(wrapped.status, 0, wrapped.stderr);
  const lines = fs.readFileSync(briefPath, "utf8").trimEnd().split("\n");
  const replaced = /REPORT-PREREVIEW: .*names the brief digest but not its text, so the brief was replaced/;
  refused(withPrompt((prompt) => prompt.replace(lines[5], lines[5].replace("green", "red"))), replaced);
  refused(withPrompt((prompt) => prompt.replace(lines[lines.length - 1] + "\n", "")), replaced);
  refused(withPrompt((prompt) => prompt.replace(lines[8] + "\n" + lines[9], lines[9] + "\n" + lines[8])), replaced);
  refused(withPrompt((prompt) => prompt.replace(/^prereview-brief: .*$/m, (line) => "see " + line)), /REPORT-PREREVIEW: .*has no line "prereview-brief: /);
});

test("the receipt keeps the transcript hash, and verify-report refuses a transcript that no longer starts with it", (t) => {
  const { repo, head, recorded } = recordWith(t);
  assert.equal(recorded.status, 0, recorded.stderr);
  const body = fs.readFileSync(path.join(receiptDir(repo), head + ".json"), "utf8");
  assert.match(body, /"attackerTranscripts": "agent:claude:atk\w+ [0-9a-f]{64} \d+ test_model"/);
  assert.equal(run(repo, ["verify-report", head]).status, 0);
  const original = writeTranscript(attackerOf(head), head);
  fs.writeFileSync(original, "tampered\n" + fs.readFileSync(original, "utf8"));
  refused(run(repo, ["verify-report", head]), /REPORT-PREREVIEW: attacker agent:claude:atk\w+: .*no longer starts with the transcript that was recorded/);
  fs.rmSync(original);
  const absent = run(repo, ["verify-report", head]);
  assert.equal(absent.status, 0, absent.stderr);
});

test("verify-report reads the stored lane report, so a section removed from the copy cannot pass", (t) => {
  const { repo, head } = recordWith(t);
  const receipt = fs.readFileSync(path.join(receiptDir(repo), head + ".json"), "utf8");
  const sum = receipt.match(/"laneReportSha256": "([0-9a-f]{64})"/)[1];
  const copy = path.join(receiptDir(repo), "reports", sum + ".md");
  fs.writeFileSync(copy, fs.readFileSync(copy, "utf8").replace(/## Pre-review attack[\s\S]*?(?=Lane-Status)/, ""));
  refused(run(repo, ["verify-report", head]), /REPORT-COPY|REPORT-PREREVIEW/);
});

test("prereview-brief prints the digest line, the brief and the head the transcript check looks for", (t) => {
  const repo = makeRepo(t);
  const head = git(repo, "rev-parse", "HEAD");
  const result = run(repo, ["prereview-brief", "--head", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, attackPrompt(head));
  refused(run(repo, ["prereview-brief"]), /needs --head/);
});

test("import refuses an APPROVE receipt that has no attackerTranscripts entry for an attacker", (t) => {
  const { repo, base, head } = recordWith(t);
  const out = path.join(os.tmpdir(), "bundle-" + process.pid + ".tar");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bundle-x-"));
  t.after(() => { fs.rmSync(out, { force: true }); fs.rmSync(dir, { recursive: true, force: true }); });
  assert.equal(run(repo, ["export", base + ".." + head, "--out", out]).status, 0);
  const target = makeRepo(t);
  const clean = run(target, ["import", out]);
  assert.equal(clean.status, 0, clean.stderr);
  spawnSync("tar", ["-xf", out, "-C", dir]);
  const receipt = path.join(dir, head + ".json");
  fs.writeFileSync(receipt, fs.readFileSync(receipt, "utf8").replace(/ *"attackerTranscripts": .*\n/, ""));
  spawnSync("bash", ["-c", "cd " + JSON.stringify(dir) + " && tar -cf " + JSON.stringify(out) + " *.json reports"]);
  const other = makeRepo(t);
  refused(run(other, ["import", out]), /REPORT-PREREVIEW: the receipt has no attackerTranscripts entry for attacker agent:claude:atk\w+/);
});

test("a lane report with no Playbook line, or a playbook that is no file, is refused with REPORT-PLAYBOOK", (t) => {
  refused(recordWith(t, { mutate: (text) => text.replace(/^Playbook: .*\n/m, "") }).recorded, /REPORT-PLAYBOOK: .*no line "Playbook: <absolute path of a playbooks\/\*\.md>"/);
  refused(recordWith(t, { mutate: (text) => text.replace(/^Playbook: \S+/m, "Playbook: playbooks/feature.md") }).recorded, /REPORT-PLAYBOOK/);
  refused(recordWith(t, { mutate: (text) => text.replace(/^Playbook: \S+/m, "Playbook: /nowhere/playbooks/feature.md") }).recorded, /REPORT-PLAYBOOK: the playbook \/nowhere\/playbooks\/feature.md .* is not a file/);
});

test("a claude author must have read the playbook in its main session transcript", (t) => {
  const author = "agent:claude:authorsession1";
  const none = recordWith(t, { author });
  refused(none.recorded, /REPORT-PLAYBOOK: .*author agent:claude:authorsession1.*Fix: add a line .*read that playbook in the author session/);
  const other = recordWith(t, { author, before: () => writeSession(author, "/elsewhere/playbooks/bug-fix.md") });
  refused(other.recorded, /REPORT-PLAYBOOK: .*holds no Read of/);
  const ok = recordWith(t, { author, before: () => writeSession(author) });
  assert.equal(ok.recorded.status, 0, ok.recorded.stderr);
  const body = fs.readFileSync(path.join(receiptDir(ok.repo), ok.head + ".json"), "utf8");
  assert.ok(body.includes('"playbook": "' + PLAYBOOK + " "), body);
  assert.equal(run(ok.repo, ["verify-report", ok.head]).status, 0);
  fs.writeFileSync(PLAYBOOK, "# feature\nchanged\n");
  refused(run(ok.repo, ["verify-report", ok.head]), /REPORT-PLAYBOOK: .* no longer has the sha256/);
  fs.writeFileSync(PLAYBOOK, "# feature\n1. do the work\n");
});

test("transcript.js read-file accepts only a Read tool_use of the exact path", (t) => {
  const reader = path.join(__dirname, "lib", "transcript.js");
  const file = path.join(os.tmpdir(), "session-" + process.pid + ".jsonl");
  t.after(() => fs.rmSync(file, { force: true }));
  const part = (name, input) => JSON.stringify({ type: "assistant", isSidechain: false, message: { content: [{ type: "tool_use", name, input }] } });
  fs.writeFileSync(file, [part("Bash", { command: "cat /a/playbooks/feature.md" }), part("Read", { file_path: "/a/playbooks/feature.md.bak" })].join("\n") + "\n");
  const code = (target) => spawnSync("node", [reader, "read-file", file, target], { encoding: "utf8" }).status;
  assert.equal(code("/a/playbooks/feature.md"), 1);
  fs.appendFileSync(file, part("Read", { file_path: "/a/playbooks/feature.md" }) + "\n");
  assert.equal(code("/a/playbooks/feature.md"), 0);
  assert.equal(spawnSync("node", [reader, "read-file", "no-such-session-1", "/a"], { encoding: "utf8", env: gitEnv() }).status, 3);
});

test("risk_tier fails closed to T3 and prints three lines", (t) => {
  const repo = makeRepo(t);
  const tierOf = (base, head) => {
    const out = spawnSync("bash", ["-c", 'source "$1"; risk_tier "$2" "$3"', "_", path.join(__dirname, "lib", "risk-tier.sh"), base, head], { cwd: repo, encoding: "utf8", env: gitEnv() });
    assert.equal(out.status, 0, out.stderr);
    return out.stdout;
  };
  const tool = (body) => {
    fs.mkdirSync(path.join(repo, "scripts", "verify"), { recursive: true });
    fs.writeFileSync(path.join(repo, "scripts", "verify", "risk-tier.js"), body);
    return commit(repo, "tier tool");
  };
  const none = git(repo, "rev-parse", "HEAD");
  const rated = tool('console.log("TIER=T0\\nTOKENS=docs\\nREASON=fixture rates T0")\n');
  const failing = tool("process.exit(1)\n");
  assert.equal(tierOf(rated, rated), "T0\ndocs\nfixture rates T0\n");
  assert.equal(tierOf(none, rated), `T3\nunknown\nThe base ${none.slice(0, 12)} has no tier tool (scripts/verify/risk-tier.js).\n`);
  assert.equal(tierOf(failing, failing), `T3\nunknown\nThe tier tool for the base ${failing.slice(0, 12)} gave no verdict.\n`);
  assert.equal(tierOf("no-such-commit", rated), "T3\nunknown\nThe range needs two commits, <base> and <head>.\n");
});

const pinOf = () => fs.readFileSync(path.join(__dirname, "lib", "prereview-rules.sh"), "utf8").match(/^PREREVIEW_RULE_COMMIT=([0-9a-f]{40})$/m)?.[1];

function oldReceiptLane(t, from) {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), here + "\n");
  git(repo, "checkout", "-q", "-f", "-B", "main", from);
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  const recorded = record(repo, from + ".." + head);
  assert.equal(recorded.status, 0, recorded.stderr);
  git(repo, "branch", "-f", "dev/build", from);
  const file = path.join(receiptDir(repo), head + ".json");
  const { attackerTranscripts, playbook, ...old } = JSON.parse(fs.readFileSync(file, "utf8"));
  const lane = laneReport(repo, head, 4, { attack: false });
  fs.writeFileSync(file, JSON.stringify({ ...old, laneReportPath: lane, laneReportSha256: storeCopy(repo, lane) }, null, 2));
  return { repo, head, from };
}

const noVerifyMerge = (repo) => {
  git(repo, "checkout", "-q", "dev/build");
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane", "lane");
  return before + "..HEAD";
};

test("a landing that does not descend from PREREVIEW_RULE_COMMIT keeps its receipt without a section", (t) => {
  const pin = pinOf();
  assert.ok(pin, "prereview-rules.sh has no PREREVIEW_RULE_COMMIT line");
  const { repo, head } = oldReceiptLane(t, git(__dirname, "rev-parse", pin + "^"));
  assert.equal(run(repo, ["verify-report", head]).status, 0, "verify-report of the old receipt");
  const checked = checkRange(repo, noVerifyMerge(repo));
  assert.equal(checked.status, 0, outputOf(checked));
  git(repo, "reset", "-q", "--hard", "dev/build~1");
  const ff = spawnSync("git", ["-c", "core.hooksPath=" + hooksPath, "merge", "--ff-only", "lane"], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.equal(ff.status, 0, outputOf(ff));
});

test("a landing that descends from PREREVIEW_RULE_COMMIT is refused when its receipt has no section, by post-merge and by the check", (t) => {
  const pin = pinOf();
  const ff = oldReceiptLane(t, pin);
  git(ff.repo, "checkout", "-q", "dev/build");
  const merged = spawnSync("git", ["-c", "core.hooksPath=" + hooksPath, "merge", "--ff-only", "lane"], { cwd: ff.repo, encoding: "utf8", env: gitEnv() });
  assert.match(outputOf(merged), /REPORT-PREREVIEW: .*no "## Pre-review attack" section/);
  assert.match(outputOf(merged), /LANDING-RECEIPT: /);
  const nv = oldReceiptLane(t, pin);
  const result = checkRange(nv.repo, noVerifyMerge(nv.repo));
  assert.notEqual(result.status, 0, "a --no-verify landing after the pin needs the section");
  assert.match(outputOf(result), /REPORT-PREREVIEW: .*no "## Pre-review attack" section/);
});

test("a branch recorded before the rule but landing after it is refused", (t) => {
  const pin = pinOf();
  const { repo, head } = oldReceiptLane(t, git(__dirname, "rev-parse", pin + "^"));
  git(repo, "branch", "-f", "dev/build", pin);
  const checked = checkRange(repo, noVerifyMerge(repo));
  assert.notEqual(checked.status, 0, "the landing descends from the pin, whatever the lane branched from");
  assert.match(outputOf(checked), /REPORT-PREREVIEW: /);
  assert.ok(head);
});

test("the PREREVIEW_RULE_COMMIT pin is a commit in this checkout's history and not in the history of LEGACY_BEFORE", () => {
  const pin = pinOf();
  assert.ok(pin, "prereview-rules.sh has no PREREVIEW_RULE_COMMIT line");
  const legacy = fs.readFileSync(path.join(__dirname, "lib", "report-store.sh"), "utf8").match(/^LEGACY_BEFORE=([0-9a-f]{40})$/m)[1];
  const anc = (a, b) => spawnSync("git", ["merge-base", "--is-ancestor", a, b], { cwd: __dirname, env: gitEnv() }).status;
  assert.equal(anc(pin, "HEAD"), 0, "a pin outside this history exempts every landing");
  assert.notEqual(anc(pin, legacy), 0, "a pin moved back under LEGACY_BEFORE would exempt new landings");
});
