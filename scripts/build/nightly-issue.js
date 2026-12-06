#!/usr/bin/env node
"use strict";
// One open GitHub issue per red nightly suite. The job (nightly-replays-job.sh) runs it after a red suite:
//   node scripts/build/nightly-issue.js --suite <id> --sha <sha> --log <file>
// An open issue labelled nightly-red whose title is "nightly red: <suite>" gets a comment; with none, a new issue is
// opened (labels nightly-red and needs-triage). The repository is public, so the body is a redacted summary of the log.
// plan() decides, gh() is the only part that touches GitHub.
//   PARENTODO_GH                  the gh command (gh)
//   PARENTODO_NIGHTLY_ISSUE_REPO  owner/name (parentodo/parentodoos)
//   PARENTODO_GH_TIMEOUT_MS       the limit of each gh call (120000)
// Exit: 0 done, 1 gh failed, timed out or listed something that is not a JSON list (one NIGHTLY-ISSUE line on stderr), 2 usage.
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const LABEL = "nightly-red";
const TRIAGE_LABEL = "needs-triage";
const SUMMARY_LINES = 30;
const LINE_CHARS = 200;
const GH_TIMEOUT_MS = 120000;
const USAGE = "usage: nightly-issue.js --suite <id> --sha <sha> --log <file>";

const titleOf = (suite) => `nightly red: ${suite}`;

// The issue goes to a public repository, so the body holds a short summary of the log, never the log: a few lines of
// fixed shapes, with local paths, the host name and token shapes taken out. The log stays on the gate host.
const ANSI = /\x1b\[[0-9;]*m/g;
const LOCAL_PATH = /\/(?:Users|Volumes|private|var|tmp|opt|home)\/[^\s'"`<>)\]]*/g;
const SECRETS = [
  /-----BEGIN [A-Z ]*KEY-----[\s\S]*?(?:-----END [A-Z ]*KEY-----|$)/g,
  /x-access-token:\S*/gi,
  /\b(?:ghp|gho|ghs|ghu|ghr)_\w+/g,
  /\bgithub_pat_\w+/g,
  /\bAIza[\w-]{10,}/g,
  /\bBearer\s+[\w.~+\/=-]+/gi,
];
// The lookahead capture keeps the run atomic, so a file path with an extension is skipped, not cut short and redacted.
const LONG_RUN =
  /((?:=|:|token)\s*)(?=([A-Za-z0-9+\/_-]{32,}={0,2}))\2(?!(?:\.[\w-]+)*\.(?:js|mjs|cjs|ts|sh|swift|json|txt|md|py|tla|cfg|log|ya?ml)\b)/gi;

function redact(line, host) {
  let out = line.replace(ANSI, "");
  if (host && host.length >= 3) out = out.split(host).join("<host>");
  out = out.replace(LOCAL_PATH, "<path>");
  for (const secret of SECRETS) out = out.replace(secret, "<redacted>");
  return out.replace(LONG_RUN, "$1<redacted>").slice(0, LINE_CHARS);
}

// The lines worth reading, by kind, in this order: the sweep steps, the checks run-checks failed, the replays result,
// preflight refusals and warnings, the names of the failing node tests, the run-checks refusals (one per broken check,
// so they come last and cannot push the others out). Only the first SUMMARY_LINES are kept.
const KINDS = [
  (line) => /^\[nightly-harness-sweep\] .*: (?:PASS|FAIL) \(exit \d+, \d+s\)$/.test(line),
  (line) => /^run-checks: FAILED /.test(line),
  (line) => /^\[nightly-replays\] .*\b(?:PASS|FAIL)\b/.test(line),
  (line) => /^\[preflight\] .*(?:refuse|warn|fail)/i.test(line),
  (line) => /^\s*✖ /.test(line) && !/failing tests:/.test(line),
  (line) => /^RUN-CHECKS: /.test(line),
];

function checkLines(line) {
  const names = line.slice("run-checks: FAILED ".length).replace(/ \(\d+ checks ran.*$/, "").split(" ").filter(Boolean);
  const out = [];
  let cur = "";
  for (const name of names) {
    const next = cur ? `${cur} ${name}` : `run-checks: FAILED ${name}`;
    if (cur && next.length > LINE_CHARS) {
      out.push(cur);
      cur = `run-checks: FAILED ${name}`;
    } else cur = next;
  }
  if (cur) out.push(cur);
  return out;
}

function summarize(logText, host) {
  const lines = logText.split("\n").map((line) => line.replace(ANSI, "").trimEnd());
  const picked = new Set();
  for (const kind of KINDS) {
    for (const line of lines) {
      if (!kind(line)) continue;
      const text = line.trim().replace(/ \(\d+(?:\.\d+)?ms\)$/, "");
      for (const one of text.startsWith("run-checks: FAILED ") ? checkLines(text) : [text]) picked.add(redact(one, host));
    }
  }
  return [...picked].slice(0, SUMMARY_LINES);
}

// The fence is longer than any run of backticks in the summary, so a log line cannot close it.
function fenced(text) {
  const longest = Math.max(0, ...(text.match(/`+/g) || []).map((run) => run.length));
  const fence = "`".repeat(Math.max(3, longest + 1));
  return `${fence}\n${text.replace(/\n$/, "")}\n${fence}`;
}

function body({ suite, sha, summary, date }) {
  const shown = summary.length ? summary.join("\n") : `(no summary line found; read ${suite}.log in the nightly folder on the gate host)`;
  return [
    `Suite: ${suite}`,
    `Commit: ${sha}`,
    `Date: ${date}`,
    "",
    "Summary:",
    "",
    fenced(shown),
    "",
    `The full log stays on the gate host as ${suite}.log in the nightly folder. Fix: read it and fix the suite. The next PASS of scripts/build/nightly-replays-job.sh clears NIGHTLY-RED; this issue stays open until someone closes it.`,
    "",
  ].join("\n");
}

function plan(openIssues, facts) {
  const title = titleOf(facts.suite);
  const match = openIssues.find((issue) => issue.title === title);
  if (match) return { action: "comment", number: match.number, body: body(facts) };
  return { action: "create", title, labels: [LABEL, TRIAGE_LABEL], body: body(facts) };
}

function summaryOf(file) {
  try {
    return summarize(fs.readFileSync(file, "utf8"), os.hostname());
  } catch {
    return ["(the log could not be read)"];
  }
}

class GhFailed extends Error {}

function main(argv, env) {
  const args = {};
  for (let i = 0; i < argv.length; i += 2) {
    if (!["--suite", "--sha", "--log"].includes(argv[i]) || argv[i + 1] === undefined) return fail2();
    args[argv[i].slice(2)] = argv[i + 1];
  }
  if (!args.suite || !args.sha || !args.log) return fail2();

  const gh = env.PARENTODO_GH || "gh";
  const repo = env.PARENTODO_NIGHTLY_ISSUE_REPO || "parentodo/parentodoos";
  const timeout = Number(env.PARENTODO_GH_TIMEOUT_MS) || GH_TIMEOUT_MS;
  const ghFailed = (ghArgs, why) => new GhFailed(`NIGHTLY-ISSUE: gh ${ghArgs.slice(0, 2).join(" ")} ${why} at scripts/build/nightly-issue.js. Fix: run gh auth status, then run the command again by hand: node scripts/build/nightly-issue.js --suite ${args.suite} --sha ${args.sha} --log ${args.log}`);
  const run = (...ghArgs) => {
    const r = spawnSync(gh, ghArgs, { encoding: "utf8", timeout });
    if (r.status !== 0) throw ghFailed(ghArgs, `failed (${r.error ? r.error.message : `exit ${r.status}: ${(r.stderr || "").trim().split("\n")[0]}`})`);
    return r.stdout;
  };
  const listOpen = () => {
    const listArgs = ["issue", "list", "--repo", repo, "--state", "open", "--label", LABEL, "--json", "number,title", "--limit", "100"];
    const text = run(...listArgs);
    let open;
    try { open = JSON.parse(text); } catch {}
    if (!Array.isArray(open)) throw ghFailed(listArgs, `printed output that is not a JSON list (${JSON.stringify(text.slice(0, 60))})`);
    return open;
  };

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "nightly-issue-"));
  try {
    const open = listOpen();
    const p = plan(open, { suite: args.suite, sha: args.sha, summary: summaryOf(args.log), date: new Date().toISOString() });
    const bodyFile = path.join(dir, "body.md");
    fs.writeFileSync(bodyFile, p.body);
    if (p.action === "comment") {
      run("issue", "comment", String(p.number), "--repo", repo, "--body-file", bodyFile);
    } else {
      run("label", "create", LABEL, "--force", "--repo", repo, "--color", "B60205", "--description", "A nightly suite is red");
      run("issue", "create", "--repo", repo, "--title", p.title, ...p.labels.flatMap((label) => ["--label", label]), "--body-file", bodyFile);
    }
    return 0;
  } catch (error) {
    if (!(error instanceof GhFailed)) throw error;
    console.error(error.message);
    return 1;
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function fail2() {
  console.error(USAGE);
  return 2;
}

if (require.main === module) process.exit(main(process.argv.slice(2), process.env));

module.exports = { plan };
