#!/usr/bin/env node
// ARCH_RATCHET_RAISED: scripts/verify/arch-ratchet-baseline.json may only shrink.
// ARCH_RATCHET_DUPLICATE_KEY: no object in it may list a key twice (JSON.parse and the Swift
// checker would read different entries).
// The architecture checker accepts a file whose site count equals its entry, so a raised
// count or a new entry would let new sites through. This compares the baseline with an
// older copy: --staged against HEAD, --all against every merge base of HEAD with dev/build
// and origin/dev/build (lib/landing-base.js: the remote side of a push to dev/build, HEAD
// itself only for a lane push of a landed head; PARENTODO_RATCHET_BASE overrides the refs). An entry may follow its file through a rename that git detects, with the
// same or a lower count. One exception: a rule id that is newly ratcheted may bring its first entries. That is an id that
// ratchetedRuleIDs (LayerConfig+Sources.swift) lists now but did not list at the older copy, and that the older
// ArchitectureRules/Sources never mention (a hard ban moved into the ratchet cannot bring entries). In --staged the older
// copy is HEAD, so "newly" means "in the same commit": the commit that adds the id to the set and its entries together.
// A commit that removes or renames any rule id gets no exception for any id: an id in the older ratchetedRuleIDs that the
// newer set lacks, or a ruleID: "X" literal in the older rule sources that the newer ones lack (read with // and /* */
// comments stripped, so a dead mention in a comment keeps nothing alive). A set or rule source that cannot be read gives no
// exception. The exception also needs the baselines to agree: if any entry of the older baseline is removed or lowered
// (an id's block gone, a file entry gone, a count down; a file entry that follows a git-detected rename with the same or a
// higher count stays), no id gets it. A rename or a split moves old sites into a new id, and the spelling of ids cannot tell
// that apart from a real new rule, but the old entries can: a commit that adds a newly ratcheted rule leaves every old entry
// exactly as it was, and shrinking old entries goes in another commit. A dead old id cannot keep its counts either: the Swift
// checker's ARCH_RATCHET_STALE rejects them. In --staged during a merge (MERGE_HEAD), an entry may be as high as the larger of HEAD's and
// MERGE_HEAD's count, a shrink is a count below the smaller of the two, and an id is newly ratcheted only when both parents lack it. Git hooks run it through
// scripts/verify/checks.d/31-arch-ratchet-raise.sh.
"use strict";

const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const BASELINE = "scripts/verify/arch-ratchet-baseline.json";
const SOURCES = "parentodo-ios/Parentodo/Sources/";
const LAYER_CONFIG = "parentodo-ios/ArchitectureRules/Sources/architecture-check/LayerConfig+Sources.swift";
const RULES_SOURCES = "parentodo-ios/ArchitectureRules/Sources";

/**
 * Entries that are new or whose count went up, as violation lines.
 * renames maps a path below Sources/ to the path it was renamed from.
 * allowedNewly holds the rule ids whose new entries are allowed (see the header).
 */
function raised(baseText, headText, renames = new Map(), allowedNewly = new Set(), shrinkBaseText = baseText) {
  const base = JSON.parse(baseText).rules || {};
  const head = JSON.parse(headText).rules || {};
  const duplicate = duplicateProblem(headText);
  if (duplicate) return [duplicate];
  const shrinkBase = shrinkBaseText === baseText ? base : JSON.parse(shrinkBaseText).rules || {};
  const newlyRatcheted = shrinks(shrinkBase, head, renames) ? new Set() : allowedNewly;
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
      } else if (newlyRatcheted.has(ruleID)) {
        continue;
      } else {
        what = `adds a new entry for ${file} (${now})`;
        fix = `delete the entry and fix the new [ARCH:${ruleID}] site with the fix the build prints. If you renamed the file, stage the rename (git mv old new, or git add both paths) so git sees it, and keep the same or a lower count. A file split in two is not a rename: fix the sites in the new file`;
      }
      problems.push(`ARCH_RATCHET_RAISED: the ${ruleID} baseline ${what}; old sites may only go down, at ${BASELINE}:1. Fix: ${fix}.`);
    }
  }
  return problems;
}

/** The entries of two baselines as one: each count merged by pick (Math.max keeps every entry, Math.min only those in both). */
function combine(a, b, pick) {
  const out = {};
  for (const ruleID of new Set([...Object.keys(a), ...Object.keys(b)])) {
    for (const file of new Set([...Object.keys(a[ruleID] || {}), ...Object.keys(b[ruleID] || {})])) {
      const [x, y] = [(a[ruleID] || {})[file], (b[ruleID] || {})[file]];
      if (pick === Math.min && !(x && y)) continue;
      out[ruleID] = out[ruleID] || {};
      out[ruleID][file] = { ...(x || y), count: x && y ? pick(x.count, y.count) : (x || y).count };
    }
  }
  return JSON.stringify({ rules: out });
}

/** The merged-in side of a merge in progress as { rev, text }, or null when there is none or its baseline cannot be read. */
function mergeSide(root) {
  try {
    const rev = git(root, ["rev-parse", "-q", "--verify", "MERGE_HEAD"]).trim();
    const text = textAt(root, rev, BASELINE);
    if (!rev || text === null) return null;
    JSON.parse(text);
    return { rev, text };
  } catch {
    return null;
  }
}

/** True when any entry of base is gone from head or lower there; a file entry may follow a rename. */
function shrinks(base, head, renames) {
  const renamedTo = new Map([...renames].map(([to, from]) => [from, to]));
  return Object.entries(base).some(([ruleID, files]) => {
    const headFiles = head[ruleID] || {};
    return Object.entries(files).some(([file, old]) => {
      const now = headFiles[file] || headFiles[renamedTo.get(file)];
      return !now || now.count < old.count;
    });
  });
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
  return execFileSync("git", args, { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], maxBuffer: 1 << 28 });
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

/** The baseline text at a revision spec such as "HEAD:" or ":" (the index), or null when it has none. */
function baselineAt(root, prefix) {
  const spec = `${prefix}${BASELINE}`;
  return succeeds(root, ["cat-file", "-e", spec]) ? git(root, ["show", spec]) : null;
}

/** The string ids of ratchetedRuleIDs in a LayerConfig+Sources.swift text, or null when the block or its ids are missing. */
function ratchetedIDs(text) {
  if (text === null) return null;
  const block = /ratchetedRuleIDs\s*:\s*Set<String>\s*=\s*\[([^\]]*)\]/.exec(text.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, ""));
  const ids = block ? [...block[1].matchAll(/"([A-Za-z0-9_]+)"/g)].map((found) => found[1]) : [];
  return ids.length ? new Set(ids) : null;
}

/** The text of a file at a revision such as "HEAD" or "<sha>", or null when it has none there. */
function textAt(root, rev, file) {
  return succeeds(root, ["cat-file", "-e", `${rev}:${file}`]) ? git(root, ["show", `${rev}:${file}`]) : null;
}

/** True unless git proves the id string appears nowhere under the rules' Sources at rev. */
function mentionedAt(root, rev, id) {
  const found = spawnSync("git", ["grep", "-q", "-w", "-F", "-e", id, rev, "--", RULES_SOURCES], { cwd: root, stdio: "ignore" });
  return found.status !== 1;
}

const RULE_ID_LITERAL = /ruleID:\s*"([A-Za-z0-9_]+)"/g;

/** text without Swift // and (nested) /* *\/ comments; string literals are kept whole. */
function stripComments(text) {
  let out = "";
  for (let i = 0; i < text.length; ) {
    const two = text.slice(i, i + 2);
    if (two === "//") {
      while (i < text.length && text[i] !== "\n") i++;
    } else if (two === "/*") {
      let depth = 1;
      i += 2;
      while (i < text.length && depth) {
        const pair = text.slice(i, i + 2);
        if (pair === "/*") (depth++, (i += 2));
        else if (pair === "*/") (depth--, (i += 2));
        else i++;
      }
      out += " ";
    } else if (text[i] === '"') {
      let end = i + 1;
      while (end < text.length && text[end] !== '"' && text[end] !== "\n") end += text[end] === "\\" ? 2 : 1;
      out += text.slice(i, end + 1);
      i = end + 1;
    } else {
      out += text[i++];
    }
  }
  return out;
}

function ruleLiterals(text) {
  return [...stripComments(text).matchAll(RULE_ID_LITERAL)].map((found) => found[1]);
}

/** The rule id literals of the files that names lists, read with read(name); null when any read fails. */
function literalsOf(names, read) {
  const ids = new Set();
  try {
    for (const name of names) for (const id of ruleLiterals(read(name))) ids.add(id);
  } catch {
    return null;
  }
  return ids;
}

const nameList = (output) => output.split("\0").filter(Boolean);

/** The rule id literals in the rules' Sources at rev, or null when git cannot read them. */
function treeRuleLiterals(root, rev) {
  try {
    const names = nameList(git(root, ["ls-tree", "-r", "--name-only", "-z", rev, "--", RULES_SOURCES]));
    return literalsOf(names, (name) => git(root, ["show", `${rev}:${name}`]));
  } catch {
    return null;
  }
}

/** The rule id literals in the rules' Sources in the index, or null when git cannot read them. */
function indexRuleLiterals(root) {
  try {
    const names = nameList(git(root, ["ls-files", "-z", "--", RULES_SOURCES]));
    return literalsOf(names, (name) => git(root, ["show", `:${name}`]));
  } catch {
    return null;
  }
}

/** The rule id literals in the working tree's rule sources, or null when they cannot be read. */
function workingTreeRuleLiterals(root) {
  const names = [];
  const walk = (dir) => {
    for (const item of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, item.name);
      if (item.isDirectory()) walk(full);
      else names.push(full);
    }
  };
  try {
    walk(path.join(root, RULES_SOURCES));
  } catch {
    return null;
  }
  return literalsOf(names, (name) => fs.readFileSync(name, "utf8"));
}

/**
 * The ids in the head set and not in the base set that the base never mentions. Empty when either set is unreadable, when
 * an id of the base set is missing from the head set, or when a rule id literal of the base rule sources is missing from
 * headRuleIDs (a rename or removal: the new id would only be the old one under another name).
 */
function newlyRatcheted(root, baseRev, headConfigText, headRuleIDs) {
  const head = ratchetedIDs(headConfigText);
  const base = ratchetedIDs(textAt(root, baseRev, LAYER_CONFIG));
  if (!head || !base || !headRuleIDs) return new Set();
  if ([...base].some((id) => !head.has(id))) return new Set();
  const baseRuleIDs = treeRuleLiterals(root, baseRev);
  if (!baseRuleIDs || [...baseRuleIDs].some((id) => !headRuleIDs.has(id))) return new Set();
  return new Set([...head].filter((id) => !base.has(id) && !mentionedAt(root, baseRev, id)));
}

// The problems of head against one older copy of the baseline (null: none there yet). diffArgs list the renames.
function judge(root, base, head, diffArgs, newly = new Set(), shrinkBase = base) {
  if (base === null) {
    const duplicate = duplicateProblem(head);
    return duplicate ? [duplicate] : [];
  }
  const renames = parseRenames(git(root, [...diffArgs, "--", SOURCES]));
  return raised(base, head, renames, newly, shrinkBase);
}

function run(mode, root, env) {
  if (mode === "--staged") {
    if (!succeeds(root, ["rev-parse", "--verify", "--quiet", "HEAD"])) return { problems: [] };
    const head = baselineAt(root, ":");
    if (head === null) return { problems: [] };
    const config = succeeds(root, ["cat-file", "-e", `:${LAYER_CONFIG}`]) ? git(root, ["show", `:${LAYER_CONFIG}`]) : null;
    const literals = indexRuleLiterals(root);
    const headBase = baselineAt(root, "HEAD:");
    const side = headBase === null ? null : mergeSide(root);
    const newly = newlyRatcheted(root, "HEAD", config, literals);
    if (side) for (const id of newly) if (!newlyRatcheted(root, side.rev, config, literals).has(id)) newly.delete(id);
    const diffArgs = ["diff", "--cached", "-M", "--name-status", "-z", "HEAD"];
    if (!side) return { problems: judge(root, headBase, head, diffArgs, newly) };
    const [one, two] = [JSON.parse(headBase).rules || {}, JSON.parse(side.text).rules || {}];
    return { problems: judge(root, combine(one, two, Math.max), head, diffArgs, newly, combine(one, two, Math.min)) };
  }
  if (mode !== "--all") return { usage: true };
  const found = baseCommits(root, env);
  if (found.error) return { problems: [found.error] };
  const file = path.join(root, BASELINE);
  const head = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : null;
  if (head === null) return { problems: [] };
  const configFile = path.join(root, LAYER_CONFIG);
  const config = fs.existsSync(configFile) ? fs.readFileSync(configFile, "utf8") : null;
  const headRuleIDs = workingTreeRuleLiterals(root);
  const problems = found.commits.flatMap((commit) =>
    judge(root, baselineAt(root, `${commit}:`), head, ["diff", "-M", "--name-status", "-z", commit], newlyRatcheted(root, commit, config, headRuleIDs)));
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

module.exports = { raised, parseRenames, duplicateKey, ratchetedIDs };
