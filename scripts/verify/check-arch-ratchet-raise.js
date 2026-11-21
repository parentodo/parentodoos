#!/usr/bin/env node
// ARCH_RATCHET_RAISED: scripts/verify/arch-ratchet-baseline.json may only shrink.
// The architecture checker accepts a file whose site count equals its entry, so a raised
// count or a new entry would let new sites through. This compares the baseline with an
// older copy: --staged against HEAD, --all against the merge base with dev/build
// (origin/dev/build when there is no local dev/build; PARENTODO_RATCHET_BASE overrides
// the ref). An entry may follow its file through a rename that git detects, with the
// same or a lower count. Git hooks run it through
// scripts/verify/checks.d/31-arch-ratchet-raise.sh.
"use strict";

const { execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const BASELINE = "scripts/verify/arch-ratchet-baseline.json";
const SOURCES = "parentodo-ios/Parentodo/Sources/";

/**
 * Entries that are new or whose count went up, as violation lines.
 * renames maps a path below Sources/ to the path it was renamed from.
 */
function raised(baseText, headText, renames = new Map()) {
  const base = JSON.parse(baseText).rules || {};
  const head = JSON.parse(headText).rules || {};
  const problems = [];
  for (const ruleID of Object.keys(head).sort()) {
    const was = base[ruleID] || {};
    for (const file of Object.keys(head[ruleID]).sort()) {
      const from = renames.get(file);
      const moved = !was[file] && from && was[from] && !head[ruleID][from] ? from : null;
      const old = was[file] || (moved && was[moved]);
      const before = old ? old.count : 0;
      const now = head[ruleID][file].count;
      if (now <= before) continue;
      let what;
      let fix;
      if (moved) {
        what = `moves ${moved} to ${file} and raises it from ${before} to ${now}`;
        fix = `set the count back to ${before} and fix the new [ARCH:${ruleID}] site with the fix the build prints`;
      } else if (before) {
        what = `raises ${file} from ${before} to ${now}`;
        fix = `set the count back to ${before} and fix the new [ARCH:${ruleID}] site with the fix the build prints`;
      } else {
        what = `adds a new entry for ${file} (${now})`;
        fix = `delete the entry and fix the new [ARCH:${ruleID}] site with the fix the build prints. If you renamed the file, stage the rename (git mv old new, or git add both paths) so git sees it, and keep the same or a lower count. A file split in two is not a rename: fix the sites in the new file`;
      }
      problems.push(`ARCH_RATCHET_RAISED: the ${ruleID} baseline ${what}; old sites may only go down, at ${BASELINE}:1. Fix: ${fix}.`);
    }
  }
  return problems;
}

/** Renames under Sources/ in "git diff -M --name-status -z" output, keyed by the new path. */
function parseRenames(output) {
  const fields = output.split("\0");
  const renames = new Map();
  for (let i = 0; i < fields.length; ) {
    const status = fields[i];
    if (!status) break;
    if (status.startsWith("R") || status.startsWith("C")) {
      const [from, to] = [fields[i + 1], fields[i + 2]];
      if (status.startsWith("R") && from.startsWith(SOURCES) && to.startsWith(SOURCES)) {
        renames.set(to.slice(SOURCES.length), from.slice(SOURCES.length));
      }
      i += 3;
    } else {
      i += 2;
    }
  }
  return renames;
}

function git(root, args) {
  return execFileSync("git", args, { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
}

function succeeds(root, args) {
  try {
    git(root, args);
    return true;
  } catch {
    return false;
  }
}

/** The commit --all compares with, or { error } when no base ref can be found. */
function baseCommit(root, env) {
  const refs = env.PARENTODO_RATCHET_BASE ? [env.PARENTODO_RATCHET_BASE] : ["dev/build", "origin/dev/build"];
  const ref = refs.find((candidate) => succeeds(root, ["rev-parse", "--verify", "--quiet", `${candidate}^{commit}`]));
  if (!ref) {
    const fix = env.PARENTODO_RATCHET_BASE
      ? `set PARENTODO_RATCHET_BASE to a branch or commit that exists, or unset it and run: git fetch origin dev/build`
      : "run: git fetch origin dev/build";
    return { error: `ARCH_RATCHET_RAISED: cannot find ${refs.join(" or ")} to compare the baseline with, so a raised count would go unseen, at ${BASELINE}:1. Fix: ${fix}.` };
  }
  try {
    return { commit: git(root, ["merge-base", "HEAD", ref]).trim() };
  } catch {
    return { error: `ARCH_RATCHET_RAISED: this branch shares no history with ${ref}, so the baseline cannot be compared, at ${BASELINE}:1. Fix: branch from dev/build (git fetch origin dev/build, then rebase or recreate the branch on it).` };
  }
}

/** The baseline text at a revision spec such as "HEAD:" or ":" (the index), or null when it has none. */
function baselineAt(root, prefix) {
  const spec = `${prefix}${BASELINE}`;
  return succeeds(root, ["cat-file", "-e", spec]) ? git(root, ["show", spec]) : null;
}

function run(mode, root, env) {
  let base;
  let head;
  let diffArgs;
  if (mode === "--staged") {
    if (!succeeds(root, ["rev-parse", "--verify", "--quiet", "HEAD"])) return { problems: [] };
    base = baselineAt(root, "HEAD:");
    head = baselineAt(root, ":");
    diffArgs = ["diff", "--cached", "-M", "--name-status", "-z", "HEAD"];
  } else if (mode === "--all") {
    const found = baseCommit(root, env);
    if (found.error) return { problems: [found.error] };
    base = baselineAt(root, `${found.commit}:`);
    const file = path.join(root, BASELINE);
    head = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : null;
    diffArgs = ["diff", "-M", "--name-status", "-z", found.commit];
  } else {
    return { usage: true };
  }
  if (base === null || head === null) return { problems: [] };
  const renames = parseRenames(git(root, [...diffArgs, "--", SOURCES]));
  return { problems: raised(base, head, renames) };
}

function main(mode) {
  const root = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
  const result = run(mode, root, process.env);
  if (result.usage) {
    console.error("usage: check-arch-ratchet-raise.js --staged|--all");
    process.exit(2);
  }
  for (const problem of result.problems) console.log(problem);
  process.exit(result.problems.length ? 1 : 0);
}

if (require.main === module) main(process.argv[2]);

module.exports = { raised, parseRenames };
