#!/usr/bin/env node
"use strict";
// Reads the timing log of the git hooks: run-checks.sh appends one line per hook run to
// <git-common-dir>/parentodo-hook-timing.log when a hook names itself in PARENTODO_HOOK. The fields, tab-separated:
// time (UTC), hook, tree (12 hex, or -), mode, checks run, seconds, seconds waited for a check slot, exit code.
//   node scripts/verify/hook-timing.js report [--log <file>]   per hook: runs, p50 and p95 of seconds and of slot wait
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const HOOKS = ["pre-commit", "commit-msg", "pre-push"];
const NUMBER = /^\d+(\.\d+)?$/;

function parse(text) {
  const rows = [];
  let unread = 0;
  for (const line of text.split("\n")) {
    if (!line) continue;
    const fields = line.split("\t");
    const [time, hook, tree, mode, checks, seconds, wait, exit] = fields;
    if (fields.length !== 8 || ![checks, seconds, wait, exit].every((value) => NUMBER.test(value))) unread += 1;
    else rows.push({ time, hook, tree, mode, checks: Number(checks), seconds: Number(seconds), wait: Number(wait), exit: Number(exit) });
  }
  return { rows, unread };
}

// Nearest rank: the smallest value that has at least p percent of the values at or below it.
function percentile(values, p) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.max(1, Math.ceil((p / 100) * sorted.length)) - 1];
}

function report(text) {
  const { rows, unread } = parse(text);
  const names = [...HOOKS, ...new Set(rows.map((row) => row.hook).filter((hook) => !HOOKS.includes(hook)))];
  const lines = [];
  for (const hook of names) {
    const runs = rows.filter((row) => row.hook === hook);
    if (!runs.length) continue;
    const failed = runs.filter((row) => row.exit !== 0).length;
    const pair = (key) => "p50 " + percentile(runs.map((row) => row[key]), 50).toFixed(2) + " p95 " + percentile(runs.map((row) => row[key]), 95).toFixed(2);
    lines.push(hook + ": " + runs.length + " runs" + (failed ? " (" + failed + " failed)" : "") + ", seconds " + pair("seconds") + ", slot wait " + pair("wait"));
  }
  if (!rows.length && !unread) lines.push("hook-timing: no hook run is logged yet");
  if (unread) lines.push("hook-timing: " + unread + " lines are not hook runs and were left out");
  return lines.join("\n") + "\n";
}

module.exports = { parse, percentile, report };

if (require.main === module) {
  const argv = process.argv.slice(2);
  if (argv[0] !== "report" || (argv.length !== 1 && !(argv.length === 3 && argv[1] === "--log"))) {
    console.error("usage: hook-timing.js report [--log <file>]");
    process.exit(2);
  }
  const log = argv[2] || path.join(execFileSync("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { encoding: "utf8" }).trim(), "parentodo-hook-timing.log");
  if (!fs.existsSync(log)) {
    console.error("HOOK-TIMING: there is no timing log at " + log + ", so no hook of this clone has run since the log was added, at scripts/verify/hook-timing.js:1. Fix: make a commit with the hooks installed (scripts/install-git-hooks.sh), or pass the log of another clone with --log <file>.");
    process.exit(1);
  }
  process.stdout.write(report(fs.readFileSync(log, "utf8")));
}
