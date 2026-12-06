const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const { REVIEWER, AUTHOR, stampReport, storeCopy, copyPath, laneReport, git, run, makeRepo, commit, commitFiles, record, receiptDir } = require("./review-receipt.fixture.js");

// No agent marker in the environment: what a person's own terminal looks like.
const TERMINAL = { AI_AGENT: "", CLAUDECODE: "", CLAUDE_CODE_SESSION_ID: "", CODEX_THREAD_ID: "", CODEX_SANDBOX: "", OPENCODE: "", CURSOR_AGENT: "", GEMINI_CLI: "", RLM_SESSION_ID: "", PI_CODING_AGENT: "", PI_SESSION_ID: "" };
const AGENT = { ...TERMINAL, AI_AGENT: "claude-code_test_agent", CLAUDE_CODE_SESSION_ID: "63028a29-4621-4b22-8e8f-7aa077e37fa9" };

function lane(t) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const report = path.join(repo, "report.md");
  return { repo, base, head, report, range: `${base}..${head}` };
}

function recordAs(repo, range, { reviewer = REVIEWER, author = AUTHOR, verdict = "APPROVE", env = AGENT, evidence = true, extra = [] } = {}) {
  const report = path.join(repo, "report.md");
  const args = ["record", "--range", range, "--verdict", verdict, "--report", report, ...extra];
  if (reviewer !== null) args.push("--reviewer", reviewer);
  if (author !== null) args.push("--author", author);
  if (evidence) args.push("--evidence", laneReport(repo, range.slice(range.lastIndexOf("..") + 2)));
  return run(repo, args, env);
}

function refused(result, pattern, repo) {
  assert.notEqual(result.status, 0, "record must refuse");
  assert.match(result.stderr, pattern);
  assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt file may be written");
}

// Reviewer names as recorded in this clone's receipts before 2026-11-21 (measured in parentodo-review-receipts):
// 15 x "independent-reviewer", 12 x "review-subagent-opus", 2 x "prepush-reviewer". Nothing tied them to a session.
for (const name of ["independent-reviewer", "review-subagent-opus", "prepush-reviewer", "omo-native-code-reviewer (st_01a1d7d8)"]) {
  test(`record refuses the free-text reviewer "${name}" and says which form to use`, (t) => {
    const { repo, range, head } = lane(t);
    stampReport(repo, head);
    refused(recordAs(repo, range, { reviewer: name }), /REVIEWER-ID: the reviewer ".*" is free text.*Fix: pass --reviewer as agent:<runtime>:<id>/, repo);
  });
}

test("record refuses a receipt with no author, a free-text author, and reviewer equal to author", (t) => {
  const { repo, range, head } = lane(t);
  stampReport(repo, head);
  refused(recordAs(repo, range, { author: null }), /REVIEWER-ID: the receipt does not say who wrote the change.*Fix: add --author/, repo);
  refused(recordAs(repo, range, { author: "the lane" }), /REVIEWER-ID: the author "the lane" is free text/, repo);
  refused(recordAs(repo, range, { author: REVIEWER }), /reviewer and author are both agent:test:reviewer-1/, repo);
});

test("record accepts an agent reviewer with a different author and stores both ids and the recorder", (t) => {
  const { repo, range, head } = lane(t);
  stampReport(repo, head);
  const result = recordAs(repo, range);
  assert.equal(result.status, 0, result.stderr);
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  assert.equal(receipt.reviewer, REVIEWER);
  assert.equal(receipt.author, AUTHOR);
  assert.equal(receipt.recordedBy, "claude-code_test_agent/63028a29-4621-4b22-8e8f-7aa077e37fa9");
  assert.equal(run(repo, ["verify-report", head]).status, 0);
});

test("an agent session cannot record a human review; a terminal can", (t) => {
  const { repo, range, head, report } = lane(t);
  stampReport(repo, head);
  fs.appendFileSync(report, "Reviewer: human:owner\n");
  refused(recordAs(repo, range, { reviewer: "human:owner", env: AGENT }), /an agent session cannot record a review by a person \(human:owner\).*Fix: the person runs this command in their own terminal/, repo);
  const result = recordAs(repo, range, { reviewer: "human:owner", env: TERMINAL });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8")).recordedBy, "terminal");
});

test("record refuses a report that does not name the head commit, or names only another commit", (t) => {
  const { repo, range, base, report } = lane(t);
  fs.appendFileSync(report, `Reviewer: ${REVIEWER}\n`);
  refused(recordAs(repo, range), /REPORT-HEAD: the report does not name the commit it covers .* at .*report\.md:1\. Fix: review that exact commit and write a line "Reviewed head: [0-9a-f]{40}"/, repo);
  fs.appendFileSync(report, `Reviewed head: ${base}\n`);
  refused(recordAs(repo, range), /REPORT-HEAD/, repo);
});

test("record accepts a report that names the head by a short sha of seven characters", (t) => {
  const { repo, range, head, report } = lane(t);
  fs.appendFileSync(report, `Reviewer: ${REVIEWER}\nhead ${head.slice(0, 7)} reviewed\n`);
  const result = recordAs(repo, range);
  assert.equal(result.status, 0, result.stderr);
});

test("record refuses a report that does not name its reviewer", (t) => {
  const { repo, range, head, report } = lane(t);
  fs.appendFileSync(report, `Reviewed head: ${head}\n`);
  refused(recordAs(repo, range), /REVIEWER-ID: the report does not name its reviewer \(agent:test:reviewer-1\)/, repo);
});

test("record refuses an APPROVE whose report still holds a template placeholder", (t) => {
  for (const line of ["- verdict: (filled)", "Verdict:", "**Recommendation:** TBD", "verdict: <APPROVE|REQUEST_CHANGES>"]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, `${line}\n`);
    refused(recordAs(repo, range), /REPORT-PLACEHOLDER: the verdict in the report is a template placeholder.* at .*report\.md:\d+\. Fix: /, repo);
  }
});

test("record refuses an APPROVE whose report lists something unproven, inline or as a list", (t) => {
  for (const text of ["Unproven: the pull path was not run\n", "## Unproven\n\n- none\n- the pull path was not run\n", "**UNPROVEN**:\n1. migration on a real device\n"]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, text);
    refused(recordAs(repo, range), /REPORT-UNPROVEN: the report approves but still lists something unproven \(.*(pull path|real device).*\) at .*report\.md:\d+\. Fix: prove that item/, repo);
  }
});

test("an empty unproven list, and the word in running text, do not block an APPROVE", (t) => {
  for (const text of ["Unproven: none\n", "## Unproven\n\n- 없음\n\n## Next\n\n- follow-up idea\n", "The claim was unproven before this lane; the new test proves it.\n"]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, text);
    const result = recordAs(repo, range);
    assert.equal(result.status, 0, `${text}: ${result.stderr}`);
  }
});

// The last six hooks reviews approved with zero blockers but listed items outside the change under "Unproven", so the gate
// never converged. This is ~/reviews/hooks-r6.md on Jasons-Mac-Pro.local (review of 92778398's parent round) with those items
// moved to "Out of scope" with a reason each, as the owner decided on 2026-11-21.
const R6_OUT_OF_SCOPE = [
  "Unproven: none",
  "",
  "Out of scope:",
  "- The live Claude Code SessionStart notice on exit 2 — it needs a new interactive session; the docs quote is the evidence.",
  "- Real mikefarah yq: it is not installed on this machine, and the ruby/node fallback path was run instead.",
  "- The ParentodoDev scheme build -- the arm phase is the same script in both schemes, and the Parentodo scheme was built.",
  "",
  "Verdict: APPROVE",
  "",
].join("\n");

test("an APPROVE with an empty Unproven list and reasoned Out of scope items passes", (t) => {
  for (const text of [
    R6_OUT_OF_SCOPE,
    "Unproven: none\nOut of scope: the Duo UI run — the release gate runs it once\n",
    "**Unproven:** none\n\n## Out of scope\n\n- none\n",
    "Unproven:\n- none\n\nOut of scope:\n- the Duo UI run because the release gate runs it\n- device install — not in this change\n",
    "Out of scope: 없음\nOut of scope items were not read for this verdict.\n",
    "Out of scope:\n- the Duo UI run — the release gate runs it\n",
  ]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, text);
    const result = recordAs(repo, range);
    assert.equal(result.status, 0, `${text}: ${result.stderr}`);
  }
});

test("a non-empty Unproven list still blocks an APPROVE next to an Out of scope list, and the fix names Out of scope", (t) => {
  for (const text of [
    "Unproven: the pull path was not run\nOut of scope:\n- the Duo UI run — the release gate runs it\n",
    "Out of scope:\n- the Duo UI run — the release gate runs it\n\nUnproven:\n- the pull path was not run\n",
  ]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, text);
    refused(recordAs(repo, range), /REPORT-UNPROVEN: .*\(.*pull path.*\) at .*report\.md:\d+\. Fix: prove that item.*"Out of scope:".*"- <item> — <reason>"/, repo);
  }
});

// ~/reviews/hooks-r7.md on Jasons-Mac-Pro.local: at b453a46d a bullet that started with "out of scope" switched an open
// Unproven list to Out of scope, so the real Unproven items after it passed as reasoned items.
test("a bullet never opens an Out of scope list, so an Unproven item stays unproven", (t) => {
  for (const [text, item] of [
    ["Unproven:\n- Out-of-scope paths were not checked\n- the pull path was not run: needs network\n\nVerdict: APPROVE\n", "Out-of-scope paths"],
    ["Unproven:\n- out of scope stuff\n", "out of scope stuff"],
    ["Unproven:\n- none\n- Out of scope: the Duo UI run — the release gate runs it\n", "Duo UI run"],
    ["Out of scope:\n- the Duo UI run — the release gate runs it\n- Unproven: x\n", "Unproven: x"],
  ]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, text);
    const result = recordAs(repo, range);
    refused(result, /REPORT-UNPROVEN: .* at .*report\.md:\d+\. Fix: prove that item/, repo);
    assert.match(result.stderr, new RegExp(item));
  }
});

test("an Out of scope item with no reason blocks an APPROVE and the fix shows the form to write", (t) => {
  for (const [text, item] of [
    ["Unproven: none\nOut of scope:\n- real yq binary\n", "real yq binary"],
    ["Out of scope: the UI tests\n", "the UI tests"],
    ["## Out of scope\n\n1. the Duo UI run —\n", "Duo UI run"],
    ["Out of scope:\n- the Duo UI run — the release gate runs it\n- device install\n", "device install"],
    ["Out of scope:\n- yq --version output\n", "yq --version output"],
  ]) {
    const { repo, range, head, report } = lane(t);
    stampReport(repo, head);
    fs.appendFileSync(report, text);
    const result = recordAs(repo, range);
    refused(result, /REPORT-OUT-OF-SCOPE: an "Out of scope" item gives no reason \(.*\) at .*report\.md:\d+\. Fix: write the reason on the same line, as "- <item> — <reason>"/, repo);
    assert.match(result.stderr, new RegExp(item));
  }
});

test("REQUEST_CHANGES may list Out of scope items without a reason", (t) => {
  const { repo, range, head, report } = lane(t);
  stampReport(repo, head);
  fs.appendFileSync(report, "Out of scope:\n- real yq binary\n");
  const result = recordAs(repo, range, { verdict: "REQUEST_CHANGES", evidence: false });
  assert.equal(result.status, 0, result.stderr);
});

test("REQUEST_CHANGES may list unproven items and needs no lane report", (t) => {
  const { repo, range, head, report } = lane(t);
  stampReport(repo, head);
  fs.appendFileSync(report, "Unproven: the pull path was not run\n");
  const result = recordAs(repo, range, { verdict: "REQUEST_CHANGES", evidence: false });
  assert.equal(result.status, 0, result.stderr);
});

test("record refuses an APPROVE without a lane report", (t) => {
  const { repo, range, head } = lane(t);
  stampReport(repo, head);
  refused(recordAs(repo, range, { evidence: false }), /LANE-REPORT: an APPROVE receipt needs the lane report.*Fix: add --evidence <lane report>/, repo);
});

// [custom-todo-client] asked for review with 29 files uncommitted (audit W1-23): the tree that passed was not the head.
test("record refuses a worktree with uncommitted or untracked files and names them", (t) => {
  const { repo, range, head } = lane(t);
  stampReport(repo, head);
  fs.writeFileSync(path.join(repo, "left-over.swift"), "struct LeftOver {}\n");
  refused(recordAs(repo, range), /TREE-DIRTY: this worktree has uncommitted or untracked files.*\n\?\? left-over\.swift\nFix: commit the finished work/, repo);
  fs.rmSync(path.join(repo, "left-over.swift"));
  assert.equal(recordAs(repo, range).status, 0);
});

test("a self receipt also needs a report that names the head", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  const args = ["record", "--self", "--range", `${base}..${head}`, "--reviewer", "docs-lane", "--verdict", "APPROVE", "--report", path.join(repo, "report.md")];
  refused(run(repo, args), /REPORT-HEAD/, repo);
  stampReport(repo, head);
  assert.equal(run(repo, args).status, 0);
});

test("verify-report refuses a receipt written by hand with a free-text reviewer", (t) => {
  const { repo, base, head, report } = lane(t);
  stampReport(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "independent-reviewer", kind: "independent",
    verdict: "APPROVE", reportPath: report, reportSha256: storeCopy(repo, report), laneReportPath: report, laneReportSha256: storeCopy(repo, report),
    recordedAt: new Date().toISOString(),
  }, null, 2));
  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /REVIEWER-ID: the reviewer "independent-reviewer" is free text/);
});

test("verify-report refuses when the report was replaced after the receipt was recorded", (t) => {
  const { repo, range, head, report } = lane(t);
  assert.equal(record(repo, range).status, 0);
  fs.writeFileSync(copyPath(repo, head), "# review\n\nAPPROVE\n\nDONE-VERIFIED\n\nTest run with 4 tests\n\nUnproven: everything\n");
  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /REPORT-COPY: the store copy .* no longer has sha256/);
});

test("range prints the merge base and HEAD as full SHAs for --range", (t) => {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const head = commit(repo, "lane work");
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "other landing");
  git(repo, "checkout", "-q", "fix/lane");
  const result = run(repo, ["range"]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.trim(), `${base}..${head}`);
  assert.notEqual(run(repo, ["range", "no-such-branch"]).status, 0);
});

test("direct-exempt --staged judges the staged change by the direct-commit rule", (t) => {
  const repo = makeRepo(t);
  const stage = (file, content) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
    git(repo, "add", "-A");
  };
  stage("docs/x.md", "# x\n");
  assert.equal(run(repo, ["direct-exempt", "--staged"]).status, 0);
  stage("functions/src/a.js", "module.exports = 1;\n");
  const result = run(repo, ["direct-exempt", "--staged"]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /the staged change changes files that are not docs or tests:\n\s+functions\/src\/a\.js/);
});

// 2026-11-30: two lanes recorded independent receipts whose reviewer was their own Claude Code subagent (oracle-141,
// prereview-k8). A subagent runs inside the session that spawned it, so its review is not a separate session.
const SUBAGENT_REVIEWERS = ["a79153c6dbc062ad7", "ae4440bc18f09d3ca"];
const CLAUDE_AUTHOR = "agent:claude:11111111-2222-4333-8444-555555555555";

// Stamp the report for a Claude reviewer: report_rule needs the reviewer id and head, but stampReport hardcodes the
// fixture reviewer, so this writes the lines the claude receipt needs instead.
function claudeRecord(t, reviewer, author = CLAUDE_AUTHOR) {
  const { repo, range, head, report } = lane(t);
  fs.appendFileSync(report, `Reviewed head: ${head} Reviewer: ${reviewer}\n`);
  return { result: recordAs(repo, range, { reviewer, author }), repo };
}

test("record refuses a Claude Code subagent id as the reviewer and writes no receipt", (t) => {
  for (const sub of SUBAGENT_REVIEWERS) {
    const { result, repo } = claudeRecord(t, `agent:claude:${sub}`);
    refused(result, /REVIEWER-ID: .* is a Claude Code subagent id, not an independent session/, repo);
  }
});

test("record refuses a Claude reviewer id that is not a session UUID", (t) => {
  const { result, repo } = claudeRecord(t, "agent:claude:not-a-session");
  refused(result, /REVIEWER-ID: .* is not a Claude Code session id/, repo);
});

test("record accepts a Claude Code session id as the reviewer", (t) => {
  for (const id of ["63028a29-4621-4b22-8e8f-7aa077e37fa9", "63028a2946214b228e8f7aa077e37fa9"]) {
    const { result } = claudeRecord(t, `agent:claude:${id}`);
    assert.equal(result.status, 0, result.stderr);
  }
});

test("record still accepts a prime-agent reviewer id", (t) => {
  const { result } = claudeRecord(t, "agent:prime-agent:01a2257a-6b28-745e-bf4c-84bc2c1d0d15");
  assert.equal(result.status, 0, result.stderr);
});

const PI_SESSION = "01a1a261-c22f-7787-a864-840cc200c1b4";
const PRIME_SESSION = "01a24973-095d-70c0-bd3b-6b0c5fd5b9c5";

for (const reviewer of [`agent:pi:${PI_SESSION}`, `agent:prime-agent:${PRIME_SESSION}`]) {
  test(`record accepts ${reviewer} as an independent reviewer`, (t) => {
    const { result } = claudeRecord(t, reviewer);
    assert.equal(result.status, 0, result.stderr);
  });
}

test("record refuses a prime-agent subagent handle and says which id to use", (t) => {
  const { result, repo } = claudeRecord(t, "agent:prime-agent:sub-3228d9d5");
  refused(result, /REVIEWER-ID: .* is a prime-agent subagent handle.*Fix: .*RLM_SESSION_ID.*rlm\.list_subagents\(\)/, repo);
});

test("record refuses a pi or prime-agent id that is not a dashed UUID and names the env var to read", (t) => {
  let { result, repo } = claudeRecord(t, "agent:pi:a0b1c2d3");
  refused(result, /REVIEWER-ID: .* is not a pi session id.*Fix: .*PI_SESSION_ID/, repo);
  ({ result, repo } = claudeRecord(t, "agent:prime-agent:not-a-session"));
  refused(result, /REVIEWER-ID: .* is not a prime-agent session id.*Fix: .*RLM_SESSION_ID/, repo);
});

for (const [name, env] of [["RLM_SESSION_ID", { RLM_SESSION_ID: PRIME_SESSION }], ["PI_CODING_AGENT", { PI_CODING_AGENT: "true" }], ["PI_SESSION_ID", { PI_SESSION_ID: PI_SESSION }]]) {
  test(`${name} in the environment blocks recording a human reviewer`, (t) => {
    const { repo, range, head } = lane(t);
    stampReport(repo, head);
    refused(recordAs(repo, range, { reviewer: "human:owner", env: { ...TERMINAL, ...env } }), /REVIEWER-ID: an agent session cannot record a review by a person/, repo);
  });
}

test("recordedBy names the pi and prime-agent session that recorded", (t) => {
  for (const [env, want] of [[{ AI_AGENT: "pi", PI_CODING_AGENT: "true", PI_SESSION_ID: PI_SESSION }, `pi/${PI_SESSION}`], [{ RLM_SESSION_ID: PRIME_SESSION }, `prime-agent/${PRIME_SESSION}`]]) {
    const { repo, range, head } = lane(t);
    stampReport(repo, head);
    const result = recordAs(repo, range, { env: { ...TERMINAL, ...env } });
    assert.equal(result.status, 0, result.stderr);
    const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
    assert.equal(receipt.recordedBy, want);
  }
});
