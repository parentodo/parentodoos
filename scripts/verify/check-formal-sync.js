#!/usr/bin/env node
"use strict";
// FORMAL_SYNC: a formal model must not silently describe code that has moved on.
//   node scripts/verify/check-formal-sync.js [--staged|--all]
//   node scripts/verify/check-formal-sync.js --fingerprint [skill...]   (a named skill: the value alone; none: "<skill> <value>" each)
// Each .agents/skills/formal-*/ folder carries coverage.txt: one "fingerprint <hex>" line plus the files the model covers,
// one entry per line: a path, a folder ending in "/", or a glob (* and ? stay inside one path segment, ** crosses them).
// The fingerprint hashes the git blob ids and paths of the covered files and of the model (the skill folder without
// coverage.txt and *.md). Whoever re-runs the model writes the value --fingerprint prints (read from the index) into
// coverage.txt in the same commit as the model update; --fingerprint never writes it, and the independent receipt on
// .agents/** judges that the model really was re-run.
//   --staged  compare with the index (pre-commit)
//   --all     compare with HEAD (pre-push, CI)
// Only content counts, so a rebase, cherry-pick, amend, squash, fresh clone or gc that keeps the content passes, and any
// change to the covered files or the model without a new fingerprint fails. A model known to lag passes only while
// formal-sync-baseline.json gives a reason and the fingerprint of the lagging content.
const crypto = require("node:crypto");
const { REPO_ROOT, parseMode, git } = require("./lib/repo-files");

const SKILLS_DIR = ".agents/skills";
const BASELINE_REL = "scripts/verify/formal-sync-baseline.json";
const SKILL_RE = /^\.agents\/skills\/(formal-[^/]+)\//;
const fixFor = (skill) =>
  `Fix: run /maintain-formal-verification-skill for this skill, git add the code and model, then write the value that "node scripts/verify/check-formal-sync.js --fingerprint ${skill}" prints into the fingerprint line of its coverage.txt, in the same commit`;

function parseCoverage(text) {
  const fingerprints = [];
  const files = [];
  for (const raw of text.split("\n")) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const m = /^fingerprint\s+([0-9a-f]{64})$/.exec(line);
    if (m) fingerprints.push(m[1]);
    else files.push(line);
  }
  return { fingerprint: fingerprints.length === 1 ? fingerprints[0] : null, fingerprintLines: fingerprints.length, files };
}

function entryMatcher(entry) {
  if (entry.endsWith("/")) return (p) => p.startsWith(entry);
  const glob = { "**/": "(?:.*/)?", "**": ".*", "*": "[^/]*", "?": "[^/]" };
  const source = entry
    .split(/(\*\*\/?|\*|\?)/)
    .map((part) => glob[part] ?? part.replace(/[.+^${}()|[\]\\]/g, "\\$&"))
    .join("");
  const re = new RegExp(`^${source}$`);
  return (p) => re.test(p);
}

// path -> blob id, from the index (rev null) or a commit. A blob id hashes the bytes git stores (after the clean filters,
// so a CRLF checkout of an LF blob changes nothing) and leaves out the file mode.
function snapshot(root, rev) {
  const out = rev ? git(["ls-tree", "-r", "-z", "--full-tree", rev], root) : git(["ls-files", "-s", "-z"], root);
  const blobs = new Map();
  for (const record of out.split("\0")) {
    if (!record) continue;
    const tab = record.indexOf("\t");
    const [mode, second, third] = record.slice(0, tab).split(" ");
    if (mode === "160000" || (!rev && third !== "0")) continue;
    blobs.set(record.slice(tab + 1), rev ? third : second);
  }
  return blobs;
}

// The covered files and the model of one skill in a snapshot, their fingerprint, and the entries that match no file.
function fingerprintOf(blobs, skill, files) {
  const dir = `${SKILLS_DIR}/${skill}/`;
  const coverage = `${dir}coverage.txt`;
  const matchers = files.map(entryMatcher);
  const unmatched = new Set(files);
  const paths = [];
  for (const p of blobs.keys()) {
    if (p === coverage) continue;
    const hits = files.filter((_, i) => matchers[i](p));
    for (const f of hits) unmatched.delete(f);
    if (hits.length || (p.startsWith(dir) && !p.endsWith(".md"))) paths.push(p);
  }
  const text = paths.sort().map((p) => `${blobs.get(p)} ${p}\n`).join("");
  return { fingerprint: crypto.createHash("sha256").update(text).digest("hex"), unmatched: [...unmatched] };
}

const readBlob = (root, blobs, rel) => (blobs.has(rel) ? git(["cat-file", "blob", blobs.get(rel)], root) : null);
const listSkills = (blobs) => [...new Set([...blobs.keys()].map((p) => SKILL_RE.exec(p)?.[1]).filter(Boolean))].sort();

// skill -> fingerprint of its covered files and model in the index (rev null) or a commit.
function fingerprints(root, rev = null) {
  const blobs = snapshot(root, rev);
  const out = {};
  for (const skill of listSkills(blobs)) {
    const text = readBlob(root, blobs, `${SKILLS_DIR}/${skill}/coverage.txt`);
    if (text !== null) out[skill] = fingerprintOf(blobs, skill, parseCoverage(text).files).fingerprint;
  }
  return out;
}

function check(root, rev) {
  const blobs = snapshot(root, rev);
  const where = rev ?? "the index";
  const baselineText = readBlob(root, blobs, BASELINE_REL);
  const baseline = baselineText ? JSON.parse(baselineText) : {};
  const problems = [];
  const skills = listSkills(blobs);
  for (const skill of skills) {
    const loc = `${SKILLS_DIR}/${skill}/coverage.txt`;
    const text = readBlob(root, blobs, loc);
    if (text === null) {
      problems.push(`FORMAL_SYNC: ${skill} has no coverage.txt in ${where}, so nothing proves its model matches the code at ${loc}:1. Fix: add coverage.txt with a fingerprint line and one covered file per line`);
      continue;
    }
    const { fingerprint, fingerprintLines, files } = parseCoverage(text);
    if (fingerprintLines !== 1 || files.length === 0) {
      problems.push(`FORMAL_SYNC: ${skill} coverage.txt needs exactly one "fingerprint <64 hex>" line (it has ${fingerprintLines}) and at least one covered file at ${loc}:1. ${fixFor(skill)}`);
      continue;
    }
    const actual = fingerprintOf(blobs, skill, files);
    for (const f of actual.unmatched) {
      problems.push(`FORMAL_SYNC: ${skill} covers "${f}", which matches no file in ${where} at ${loc}. Fix: a file moved or was deleted, or the line is not a path, folder or glob (a "sync" line is now a fingerprint line); update coverage.txt after running /maintain-formal-verification-skill`);
    }
    const entry = baseline[skill];
    if (actual.fingerprint === fingerprint) {
      if (entry) problems.push(`FORMAL_SYNC: ${skill} no longer lags behind the code at ${BASELINE_REL}. Fix: delete the "${skill}" entry`);
      continue;
    }
    const reason = entry && typeof entry.reason === "string" && entry.reason.trim();
    if (reason && entry.fingerprint === actual.fingerprint) continue;
    const lag = entry ? ` ${BASELINE_REL} records a lag of this model for fingerprint ${String(entry.fingerprint).slice(0, 12)}${reason ? "" : " with no reason"}, and the content changed since.` : "";
    problems.push(`FORMAL_SYNC: ${skill} covered files and model in ${where} give fingerprint ${actual.fingerprint.slice(0, 12)}, but coverage.txt records ${fingerprint.slice(0, 12)}, so the model was not re-checked against them at ${loc}:1.${lag} ${fixFor(skill)}`);
  }
  for (const skill of Object.keys(baseline)) {
    if (skill !== "comment" && !skills.includes(skill)) problems.push(`FORMAL_SYNC: baseline names ${skill}, which is not a formal skill at ${BASELINE_REL}. Fix: delete the entry`);
  }
  return problems;
}

function main(argv, root = REPO_ROOT) {
  if (argv[0] === "--fingerprint") {
    const all = fingerprints(root);
    const wanted = argv.slice(1).length ? argv.slice(1) : Object.keys(all);
    const unknown = wanted.filter((s) => !(s in all));
    for (const s of unknown) console.error(`FORMAL_SYNC: ${s} is not a formal skill with a coverage.txt in the index`);
    for (const s of wanted.filter((s) => s in all)) console.log(argv.length > 1 ? all[s] : `${s} ${all[s]}`);
    return unknown.length ? 1 : 0;
  }
  const problems = check(root, parseMode(argv) === "staged" ? null : "HEAD");
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, parseCoverage, entryMatcher, check, fingerprints, snapshot, fingerprintOf };
