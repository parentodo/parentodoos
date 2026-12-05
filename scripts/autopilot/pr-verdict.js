#!/usr/bin/env node
"use strict";

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { buildCard, renderCard } = require("./lib/verdict-card");

const USAGE = "Usage: node scripts/autopilot/pr-verdict.js --pr <n> [--evidence <file>] [--as <login>] [--now <iso>] [--json] [--help]";
const PR_FIELDS = "number,url,title,state,isDraft,isCrossRepository,baseRefName,headRefName,headRefOid,author,labels,closingIssuesReferences";
const READ_ONLY_GH = new Set(["pr view", "issue view"]);
const FULL_SHA = /^[0-9a-f]{40}$/i;
const CALL_TIMEOUT_MS = 120000;

function run(file, args, options = {}) {
  if (file === "gh" && !READ_ONLY_GH.has(`${args[0]} ${args[1]}`)) {
    throw new Error(`pr-verdict runs only read-only gh commands; refusing: gh ${args.join(" ")}`);
  }
  return spawnSync(file, args, { encoding: "utf8", timeout: CALL_TIMEOUT_MS, ...options });
}

function requireOk(result, what) {
  if (result.error) throw new Error(`${what} could not run: ${result.error.message}`);
  if (result.status !== 0) {
    throw new Error(`${what} failed (exit ${result.status}): ${(result.stderr || result.stdout || "").trim()}`);
  }
  return result.stdout.trim();
}

function git(args) {
  return requireOk(run("git", args), `git ${args.join(" ")}`);
}

function tryGit(args) {
  const result = run("git", args);
  return result.status === 0 ? result.stdout.trim() : null;
}

function defaultHoldPath() {
  const dir = process.env.PARENTODO_AUTOPILOT_DIR || path.join(os.homedir(), ".claude", "orchestrate", "parentodo-autopilot");
  return path.join(dir, "HOLD");
}

function parseArgs(argv) {
  const options = { json: false };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--help" || arg === "-h") options.help = true;
    else if (arg === "--json") options.json = true;
    else if (arg === "--pr" || arg === "--evidence" || arg === "--as" || arg === "--now") {
      const value = argv[index + 1];
      if (value === undefined) return { error: `${arg} needs a value` };
      options[arg.slice(2)] = value;
      index += 1;
    } else {
      return { error: `unknown option ${arg}` };
    }
  }
  return { options };
}

function issueBlockedBy(number) {
  for (let attempt = 0; attempt < 3; attempt += 1) {
    const result = run("gh", ["issue", "view", String(number), "--json", "blockedBy"]);
    if (result.error || result.status !== 0) continue;
    try {
      const data = JSON.parse(result.stdout);
      if (Array.isArray(data?.blockedBy?.nodes)) return data.blockedBy.nodes;
    } catch {
      continue;
    }
  }
  return null;
}

function fetchBlockers(closingIssues) {
  if (!Array.isArray(closingIssues)) return undefined;
  const blockers = [];
  for (const issue of closingIssues) {
    if (!issue || issue.number === undefined || issue.state === "CLOSED") continue;
    const nodes = issueBlockedBy(issue.number);
    if (!nodes) return undefined;
    for (const node of nodes) {
      if (node?.state === "CLOSED") continue;
      blockers.push(node?.number ? `#${node.number}` : "an open blocker");
    }
  }
  return blockers;
}

function fetchPr(number) {
  const output = requireOk(run("gh", ["pr", "view", String(number), "--json", PR_FIELDS]), `gh pr view ${number}`);
  let json;
  try {
    json = JSON.parse(output);
  } catch (error) {
    throw new Error(`gh pr view ${number} returned JSON that cannot be parsed: ${error.message}`);
  }
  return {
    ...json,
    author: json.author?.login ?? json.author,
    labels: (json.labels || []).map((label) => (typeof label === "string" ? label : label.name)),
    blockers: fetchBlockers(json.closingIssuesReferences),
  };
}

function parseNameStatus(text) {
  const parts = text.split("\0").filter(Boolean);
  const changes = [];
  for (let index = 0; index + 1 < parts.length; index += 2) {
    changes.push({ status: parts[index][0], path: parts[index + 1] });
  }
  return changes;
}

function newTopLevelPaths(base, head) {
  const before = new Set(git(["ls-tree", "-d", "--name-only", "-z", base]).split("\0").filter(Boolean));
  return git(["ls-tree", "-d", "--name-only", "-z", head])
    .split("\0")
    .filter(Boolean)
    .filter((name) => !before.has(name));
}

function gatherFacts(number, evidence, now, as) {
  const supplied = evidence.pr || {};
  if (supplied.number !== undefined && Number(supplied.number) !== number) {
    throw new Error(`evidence pr.number ${supplied.number} does not match --pr ${number}`);
  }
  const facts = { ...evidence };
  delete facts.actor;
  facts.pr = { ...fetchPr(number), number };
  if (as) facts.actor = as;

  const liveBase = git(["rev-parse", "--verify", "origin/dev/build"]);
  const recordedBase = evidence.base?.expected;
  if (recordedBase !== undefined && !FULL_SHA.test(recordedBase)) throw new Error("evidence base.expected is not a full 40-hex sha");
  if (!FULL_SHA.test(liveBase)) throw new Error("cannot resolve origin/dev/build to a commit");
  const base = recordedBase || liveBase;

  const headRef = `refs/pull/${number}/head`;
  const head = tryGit(["rev-parse", "--verify", headRef]);
  if (!head || !FULL_SHA.test(head)) throw new Error(`cannot resolve ${headRef}; fetch refs/pull/${number}/head and retry`);

  facts.range = {
    base,
    head,
    headRef,
    paths: parseNameStatus(git(["diff", "--name-status", "-z", "--no-renames", base, head])),
    newTopLevel: newTopLevelPaths(base, head),
    newTargets: evidence.range?.newTargets || [],
  };
  facts.base = { expected: base, current: liveBase };

  const result = run("git", ["merge-tree", "--write-tree", base, head]);
  const stdout = result.stdout.trim();
  const tree = FULL_SHA.test(stdout.split("\n")[0] || "") ? stdout.split("\n")[0] : null;
  if (result.status === 0 && tree) facts.merge = { tree, conflict: false };
  else if (result.status !== 0 && /CONFLICT/.test(`${stdout}\n${result.stderr || ""}`)) facts.merge = { tree: null, conflict: true };
  else facts.merge = { tree: null, conflict: false, failed: (result.stderr || result.error?.message || `merge-tree exited ${result.status}`).trim() };

  if (now) facts.cardTime = now;
  else facts.cardTime ??= new Date().toISOString();
  return facts;
}

function main(argv) {
  const parsed = parseArgs(argv);
  if (parsed.error) {
    process.stderr.write(`${parsed.error}\n${USAGE}\n`);
    return 2;
  }
  const options = parsed.options;
  if (options.help) {
    process.stdout.write(`${USAGE}\n`);
    return 0;
  }
  if (!options.pr || !/^[1-9]\d*$/.test(options.pr)) {
    process.stderr.write(`--pr must be a positive integer PR number\n${USAGE}\n`);
    return 2;
  }
  const number = Number(options.pr);

  const holdPath = defaultHoldPath();
  if (fs.existsSync(holdPath)) {
    process.stderr.write(`HOLD: ${holdPath} exists; pr-verdict writes no card\n`);
    return 3;
  }

  let evidence = {};
  if (options.evidence) {
    try {
      evidence = JSON.parse(fs.readFileSync(options.evidence, "utf8"));
      if (!evidence || typeof evidence !== "object") throw new Error("top-level JSON value is not an object");
    } catch (error) {
      process.stderr.write(`pr-verdict: cannot read evidence ${options.evidence}: ${error.message}\n`);
      return 2;
    }
  }

  try {
    const card = buildCard(gatherFacts(number, evidence, options.now, options.as));
    process.stdout.write(`${options.json ? JSON.stringify(card, null, 2) : renderCard(card)}\n`);
    return 0;
  } catch (error) {
    process.stderr.write(`pr-verdict: ${error.message}\n`);
    return 2;
  }
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { main };
