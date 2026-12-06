#!/usr/bin/env node
"use strict";
// One open GitHub issue per red nightly suite. The job (nightly-replays-job.sh) runs it after a red suite:
//   node scripts/build/nightly-issue.js --suite <id> --sha <sha> --log <file>
// An open issue labelled nightly-red whose title is "nightly red: <suite>" gets a comment; with none, a new issue is
// opened (labels nightly-red and needs-triage). plan() decides, gh() is the only part that touches GitHub.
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
const TAIL_LINES = 80;
const GH_TIMEOUT_MS = 120000;
const USAGE = "usage: nightly-issue.js --suite <id> --sha <sha> --log <file>";

const titleOf = (suite) => `nightly red: ${suite}`;

// The fence is longer than any run of backticks in the log, so the log cannot close it.
function fenced(text) {
  const longest = Math.max(0, ...(text.match(/`+/g) || []).map((run) => run.length));
  const fence = "`".repeat(Math.max(3, longest + 1));
  return `${fence}\n${text.replace(/\n$/, "")}\n${fence}`;
}

function body({ suite, sha, log, tail, host, date }) {
  return [
    `Suite: ${suite}`,
    `Commit: ${sha}`,
    `Host: ${host}`,
    `Date: ${date}`,
    `Log: ${log}`,
    "",
    `Last ${TAIL_LINES} lines of the log:`,
    "",
    fenced(tail),
    "",
    "Fix: read the log and fix the suite. The next PASS of scripts/build/nightly-replays-job.sh clears NIGHTLY-RED.",
    "",
  ].join("\n");
}

function plan(openIssues, facts) {
  const title = titleOf(facts.suite);
  const match = openIssues.find((issue) => issue.title === title);
  if (match) return { action: "comment", number: match.number, body: body(facts) };
  return { action: "create", title, labels: [LABEL, TRIAGE_LABEL], body: body(facts) };
}

function tailOf(file) {
  try {
    return fs.readFileSync(file, "utf8").split("\n").slice(-(TAIL_LINES + 1)).join("\n");
  } catch {
    return "(the log could not be read)";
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
    const p = plan(open, { suite: args.suite, sha: args.sha, log: args.log, tail: tailOf(args.log), host: os.hostname(), date: new Date().toISOString() });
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
