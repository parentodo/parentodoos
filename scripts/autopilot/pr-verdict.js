#!/usr/bin/env node
"use strict";

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { buildCard, renderCard } = require("./lib/verdict-card");

const USAGE = "Usage: node scripts/autopilot/pr-verdict.js --pr <n> [--evidence <file>] [--hold <path>] [--now <iso>] [--json] [--help]";
const PR_FIELDS = "number,url,title,state,isDraft,isCrossRepository,baseRefName,headRefName,headRefOid,author,labels";

function run(file, args, options = {}) {
  if (file === "gh" && !(args[0] === "pr" && args[1] === "view")) {
    throw new Error(`pr-verdict runs only "gh pr view"; refusing: gh ${args.join(" ")}`);
  }
  return spawnSync(file, args, { encoding: "utf8", ...options });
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
    else if (arg === "--pr" || arg === "--evidence" || arg === "--hold" || arg === "--now") {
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
  };
}

function parseNameStatus(text) {
  return text
    .split("\n")
    .filter(Boolean)
    .map((line) => {
      const [status, ...rest] = line.split("\t");
      return { status: status[0], path: rest.join("\t") };
    });
}

function newTopLevelPaths(base, head) {
  const before = new Set(git(["ls-tree", "--name-only", base]).split("\n").filter(Boolean));
  return git(["ls-tree", "--name-only", head])
    .split("\n")
    .filter(Boolean)
    .filter((name) => !before.has(name));
}

function gatherFacts(number, evidence, now) {
  const facts = { ...evidence };
  if (!facts.pr) facts.pr = fetchPr(number);

  const baseSha = facts.range?.base || facts.base?.expected || git(["rev-parse", "--verify", "origin/dev/build"]);
  let headSha = facts.range?.head;
  let headRef = facts.range?.headRef;

  if (!headSha) {
    const prRef = `refs/pull/${number}/head`;
    headSha = tryGit(["rev-parse", "--verify", prRef]);
    headRef = prRef;
    if (!headSha) {
      headRef = `refs/heads/${facts.pr.headRefName}`;
      headSha = tryGit(["rev-parse", "--verify", headRef]);
      if (!headSha) throw new Error(`cannot resolve the head of PR ${number}: fetch refs/pull/${number}/head and retry`);
    }
  }

  if (!facts.range) facts.range = {};
  facts.range.base ??= baseSha;
  facts.range.head ??= headSha;
  facts.range.headRef ??= headRef || `refs/pull/${number}/head`;

  const base = facts.range.base;
  const head = facts.range.head;
  if (!facts.range.paths) facts.range.paths = parseNameStatus(git(["diff", "--name-status", "--no-renames", base, head]));
  if (!facts.range.newTopLevel) facts.range.newTopLevel = newTopLevelPaths(base, head);
  if (!facts.range.newTargets) facts.range.newTargets = [];

  if (!facts.base) facts.base = {};
  facts.base.expected ??= base;
  facts.base.current ??= tryGit(["rev-parse", "--verify", "origin/dev/build"]) || base;

  if (!facts.merge) {
    const result = run("git", ["merge-tree", "--write-tree", base, head]);
    facts.merge = result.status === 0
      ? { tree: (result.stdout.trim().split("\n")[0] || null), conflict: false }
      : { tree: null, conflict: true };
  }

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

  const holdPath = options.hold || defaultHoldPath();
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
    const card = buildCard(gatherFacts(number, evidence, options.now));
    process.stdout.write(`${options.json ? JSON.stringify(card, null, 2) : renderCard(card)}\n`);
    return 0;
  } catch (error) {
    process.stderr.write(`pr-verdict: ${error.message}\n`);
    return 2;
  }
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { main };
