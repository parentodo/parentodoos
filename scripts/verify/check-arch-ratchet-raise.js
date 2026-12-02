#!/usr/bin/env node
// ARCH_RATCHET_RAISED: scripts/verify/arch-ratchet-baseline.json may only shrink.
// ARCH_RATCHET_DUPLICATE_KEY: no object in it may list a key twice (JSON.parse and the Swift
// checker would read different entries).
// The architecture checker accepts a file whose site count equals its entry, so a raised
// count or a new entry would let new sites through. This compares the baseline with an
// older copy: --staged against HEAD, --all against every merge base of HEAD with dev/build
// and origin/dev/build (lib/landing-base.js: the remote side of a push to dev/build, HEAD
// itself only for a lane push of a landed head; PARENTODO_RATCHET_BASE overrides the refs).
// An entry may follow its file through a rename that git detects, with the same or a lower
// count. Git hooks run it through scripts/verify/checks.d/31-arch-ratchet-raise.sh.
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
function raised(baseText, headText, renames = new Map(), newRuleIDs = new Set()) {
  const base = JSON.parse(baseText).rules || {};
  const head = JSON.parse(headText).rules || {};
  const duplicate = duplicateProblem(headText);
  if (duplicate) return [duplicate];
  const problems = [];
  for (const ruleID of Object.keys(head).sort()) {
    // A rule the same commit adds has no old sites to go down, so its baseline is written from today's tree.
    if (!base[ruleID] && newRuleIDs.has(ruleID)) continue;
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

/**
 * The first key one object lists twice, as { path, key, line }, or null. JSON.parse keeps the
 * last duplicate and the Swift checker's JSONDecoder the first, so a file listed twice would
 * let this check and the build read different counts. text must already parse as JSON.
 */
function duplicateKey(text) {
  const stack = [];
  let line = 1;
  let expectKey = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c === "\n") {
      line++;
    } else if (c === "{" || c === "[") {
      stack.push({ path: childPath(stack[stack.length - 1]), keys: c === "{" ? new Set() : null, last: null });
      expectKey = c === "{";
    } else if (c === "}" || c === "]") {
      stack.pop();
      expectKey = false;
    } else if (c === ",") {
      expectKey = Boolean(stack.length && stack[stack.length - 1].keys);
    } else if (c === '"') {
      let end = i + 1;
      while (end < text.length && text[end] !== '"') end += text[end] === "\\" ? 2 : 1;
      const top = stack[stack.length - 1];
      if (expectKey && top) {
        const key = JSON.parse(text.slice(i, end + 1));
        if (top.keys.has(key)) return { path: top.path, key, line };
        top.keys.add(key);
        top.last = key;
        expectKey = false;
      }
      i = end;
    }
  }
  return null;
}

function childPath(parent) {
  if (!parent) return "";
  if (!parent.keys) return `${parent.path}[]`;
  if (!parent.path) return parent.last;
  return /^[A-Za-z0-9_]+$/.test(parent.last) ? `${parent.path}.${parent.last}` : `${parent.path}["${parent.last}"]`;
}

/** An ARCH_RATCHET_DUPLICATE_KEY violation line for text, or null. */
function duplicateProblem(text) {
  JSON.parse(text);
  const found = duplicateKey(text);
  if (!found) return null;
  const where = found.path || "the top level";
  return `ARCH_RATCHET_DUPLICATE_KEY: ${where} lists "${found.key}" twice, so this check and the build would read different counts, at ${BASELINE}:${found.line}. Fix: delete one of the two "${found.key}" entries and keep the one whose count matches the code.`;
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

/** The commits --all compares with (every landing base), or { error } when none can be found. */
function baseCommits(root, env) {
  const { landingBase, LANDING_REFS } = require("./lib/landing-base.js");
  const refs = env.PARENTODO_RATCHET_BASE ? [env.PARENTODO_RATCHET_BASE] : LANDING_REFS;
  const landing = landingBase(root, refs, env);
  if (landing.error === "no-ref") {
    const fix = env.PARENTODO_RATCHET_BASE
      ? `set PARENTODO_RATCHET_BASE to a branch or commit that exists, or unset it and run: git fetch origin dev/build`
      : "run: git fetch origin dev/build";
    return { error: `ARCH_RATCHET_RAISED: cannot find ${refs.join(" or ")} to compare the baseline with, so a raised count would go unseen, at ${BASELINE}:1. Fix: ${fix}.` };
  }
  if (landing.error === "head-is-ref") {
    return { error: `ARCH_RATCHET_RAISED: HEAD is the tip of ${landing.refs.join(" and ")} and no remote side of the push is known, so the baseline cannot be compared with what landed before, at ${BASELINE}:1. Fix: run: git fetch origin dev/build.` };
  }
  if (landing.error) {
    return { error: `ARCH_RATCHET_RAISED: this branch shares no history with ${landing.refs.join(" or ")}, so the baseline cannot be compared, at ${BASELINE}:1. Fix: branch from dev/build (git fetch origin dev/build, then rebase or recreate the branch on it).` };
  }
  return { commits: landing.commits };
}

/** The text of a file at a revision spec such as "HEAD:" or ":" (the index), or null when it has none there. */
function fileAt(root, prefix, file) {
  const spec = `${prefix}${file}`;
  return succeeds(root, ["cat-file", "-e", spec]) ? git(root, ["show", spec]) : null;
}

function baselineAt(root, prefix) {
  return fileAt(root, prefix, BASELINE);
}

const RULE_SET = "parentodo-ios/ArchitectureRules/Sources/architecture-check/LayerConfig+Sources.swift";

/** The ids in LayerConfig.ratchetedRuleIDs, or an empty set when the file has none. */
function ratchetedRuleIDs(text) {
  const decl = text ? /ratchetedRuleIDs\s*:\s*Set<String>\s*=\s*\[/.exec(text) : null;
  if (!decl) return new Set();
  const block = text.slice(decl.index, text.indexOf("]", decl.index) + 1);
  return new Set([...block.matchAll(/"([A-Z][A-Z0-9_]{2,})"/g)].map(([, id]) => id));
}

/**
 * The rule ids the landing newly puts in ratchetedRuleIDs. Only these may bring a baseline entry in the same
 * commit: a rule id quoted in some source but already ratcheted keeps its old, shrinking baseline.
 */
function newlyRatchetedRuleIDs(baseText, headText) {
  const ids = ratchetedRuleIDs(headText);
  for (const id of ratchetedRuleIDs(baseText)) ids.delete(id);
  return ids;
}

// The problems of head against one older copy of the baseline (null: none there yet). diffArgs list the renames;
// ruleTexts hold the rule-set file at the base and at the head.
function judge(root, base, head, diffArgs, ruleTexts) {
  if (base === null) {
    const duplicate = duplicateProblem(head);
    return duplicate ? [duplicate] : [];
  }
  const renames = parseRenames(git(root, [...diffArgs, "--", SOURCES]));
  return raised(base, head, renames, newlyRatchetedRuleIDs(ruleTexts.base, ruleTexts.head));
}

function run(mode, root, env) {
  if (mode === "--staged") {
    if (!succeeds(root, ["rev-parse", "--verify", "--quiet", "HEAD"])) return { problems: [] };
    const head = baselineAt(root, ":");
    if (head === null) return { problems: [] };
    const ruleTexts = { base: fileAt(root, "HEAD:", RULE_SET), head: fileAt(root, ":", RULE_SET) };
    return { problems: judge(root, baselineAt(root, "HEAD:"), head, ["diff", "--cached", "-M", "--name-status", "-z", "HEAD"], ruleTexts) };
  }
  if (mode !== "--all") return { usage: true };
  const found = baseCommits(root, env);
  if (found.error) return { problems: [found.error] };
  const file = path.join(root, BASELINE);
  const head = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : null;
  if (head === null) return { problems: [] };
  const headRules = fs.existsSync(path.join(root, RULE_SET)) ? fs.readFileSync(path.join(root, RULE_SET), "utf8") : null;
  const problems = found.commits.flatMap((commit) => judge(root, baselineAt(root, `${commit}:`), head, ["diff", "-M", "--name-status", "-z", commit], { base: fileAt(root, `${commit}:`, RULE_SET), head: headRules }));
  return { problems: [...new Set(problems)] };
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

module.exports = { raised, parseRenames, duplicateKey };
