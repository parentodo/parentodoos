#!/usr/bin/env node
"use strict";
// The tracked paths the changed-paths pin walk reaches from its seeds, one per line, for the repo at the working
// directory. risk-tier.js --report reads this list on stdin; it does not load the walk itself, because the hooks
// reach risk-tier.js and would then reach the walk too.
//   node scripts/verify/lib/pin-walk-reach.js | node scripts/verify/risk-tier.js --report
const { execFileSync } = require("node:child_process");
const { pinProblems } = require("./pin-walk");
const { answers } = require("./pin-walk-hook-answers");

const top = execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
// The agent settings start agent sessions, not landings, so their walk is no reach of the judgment.
const AGENT_SEED = ".claude/settings.json";
const reached = new Map();
pinProblems(top, { answers, reached });
const paths = new Set([...reached].filter(([seed]) => seed !== AGENT_SEED).flatMap(([, rels]) => [...rels]));
process.stdout.write([...paths].sort().map((rel) => rel + "\n").join(""));
