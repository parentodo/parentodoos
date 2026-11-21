#!/usr/bin/env node
// ARCH_RATCHET_RAISED: scripts/verify/arch-ratchet-baseline.json may only shrink.
// The architecture checker accepts a file whose site count equals its entry, so a raised
// count or a new entry would let new sites through. This compares the baseline with an
// older copy: --staged against HEAD, --all against the merge base with dev/build
// (PARENTODO_RATCHET_BASE overrides the ref). Git hooks run it through
// scripts/verify/checks.d/31-arch-ratchet-raise.sh.
"use strict";

const { execFileSync } = require("child_process");
const path = require("path");

const BASELINE = "scripts/verify/arch-ratchet-baseline.json";

/** Entries that are new or whose count went up, as violation lines. */
function raised(baseText, headText) {
  const base = JSON.parse(baseText).rules || {};
  const head = JSON.parse(headText).rules || {};
  const problems = [];
  for (const ruleID of Object.keys(head).sort()) {
    for (const file of Object.keys(head[ruleID]).sort()) {
      const was = base[ruleID] && base[ruleID][file] ? base[ruleID][file].count : 0;
      const now = head[ruleID][file].count;
      if (now <= was) continue;
      const what = was === 0 ? `adds a new entry for ${file} (${now})` : `raises ${file} from ${was} to ${now}`;
      const fix = was === 0
        ? "delete the entry and fix the new [ARCH:" + ruleID + "] site with the fix the build prints"
        : `set the count back to ${was} and fix the new [ARCH:${ruleID}] site with the fix the build prints`;
      problems.push(`ARCH_RATCHET_RAISED: the ${ruleID} baseline ${what}; old sites may only go down, at ${BASELINE}:1. Fix: ${fix}.`);
    }
  }
  return problems;
}

function git(root, args) {
  return execFileSync("git", args, { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
}

function show(root, spec) {
  try {
    return git(root, ["show", spec]);
  } catch {
    return null;
  }
}

function main(mode) {
  const root = path.resolve(__dirname, "../..");
  let base;
  let head;
  if (mode === "--staged") {
    base = show(root, `HEAD:${BASELINE}`);
    head = show(root, `:${BASELINE}`);
  } else if (mode === "--all") {
    const ref = process.env.PARENTODO_RATCHET_BASE || "dev/build";
    let mergeBase = null;
    try {
      mergeBase = git(root, ["merge-base", "HEAD", ref]).trim();
    } catch {
      mergeBase = null;
    }
    base = mergeBase ? show(root, `${mergeBase}:${BASELINE}`) : null;
    head = require("fs").readFileSync(path.join(root, BASELINE), "utf8");
  } else {
    console.error("usage: check-arch-ratchet-raise.js --staged|--all");
    process.exit(2);
  }
  if (base === null || head === null) process.exit(0);
  const problems = raised(base, head);
  for (const problem of problems) console.log(problem);
  process.exit(problems.length ? 1 : 0);
}

if (require.main === module) main(process.argv[2]);

module.exports = { raised };
