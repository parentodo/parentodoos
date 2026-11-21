#!/usr/bin/env node
"use strict";
// FORMAL_SYNC: a formal model must not silently describe code that has moved on.
//   node scripts/verify/check-formal-sync.js [--staged|--all]
// Each .agents/skills/formal-*/ folder carries coverage.txt: a "sync <sha>" line plus the files the model covers.
//   --all     fail when a covered file changed in more commits after the sync sha than the baseline allows
//   --staged  fail when a covered file is staged and that skill's coverage.txt is not staged with it
// Existing drift is a ratchet in formal-sync-baseline.json (count + reason). It may only go down.
const fs = require("node:fs");
const path = require("node:path");
const { REPO_ROOT, parseMode, listFiles, git } = require("./lib/repo-files");

const SKILLS_DIR = ".agents/skills";
const BASELINE_REL = "scripts/verify/formal-sync-baseline.json";
const FIX = "Fix: run /maintain-formal-verification-skill for this skill, then move the sync line in its coverage.txt to the new commit";

function parseCoverage(text) {
  let sync = null;
  const files = [];
  for (const raw of text.split("\n")) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const m = /^sync\s+([0-9a-f]{7,40})$/.exec(line);
    if (m) sync = m[1];
    else files.push(line);
  }
  return { sync, files };
}

function listSkills(root) {
  const dir = path.join(root, SKILLS_DIR);
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir).filter((n) => n.startsWith("formal-") && fs.statSync(path.join(dir, n)).isDirectory());
}

// A commit that changed a covered file AND moved the sync line of that skill's coverage.txt is a re-sync, not drift:
// it attests that the model was re-run for that change. The sync sha cannot name the commit that holds it.
function driftCommits(root, sync, files, coverageRel) {
  try {
    git(["cat-file", "-e", `${sync}^{commit}`], root);
  } catch {
    return null;
  }
  const lines = git(["log", "--format=%h %s", `${sync}..HEAD`, "--", ...files], root).split("\n").filter(Boolean);
  if (!coverageRel) return lines;
  const resynced = new Set(
    git(["log", "--format=%h", "-G^sync ", `${sync}..HEAD`, "--", coverageRel], root).split("\n").filter(Boolean),
  );
  return lines.filter((l) => !resynced.has(l.split(" ")[0]));
}

function checkAll(root) {
  const problems = [];
  const baselinePath = path.join(root, BASELINE_REL);
  const baseline = fs.existsSync(baselinePath) ? JSON.parse(fs.readFileSync(baselinePath, "utf8")) : {};
  const skills = listSkills(root);
  for (const skill of skills) {
    const covPath = path.join(root, SKILLS_DIR, skill, "coverage.txt");
    const loc = `${SKILLS_DIR}/${skill}/coverage.txt`;
    if (!fs.existsSync(covPath)) {
      problems.push(`FORMAL_SYNC: ${skill} has no coverage.txt, so nothing proves its model matches the code at ${loc}:1. Fix: add coverage.txt with a "sync <sha>" line and one covered file per line`);
      continue;
    }
    const { sync, files } = parseCoverage(fs.readFileSync(covPath, "utf8"));
    if (!sync || files.length === 0) {
      problems.push(`FORMAL_SYNC: ${skill} coverage.txt needs a "sync <sha>" line and at least one covered file at ${loc}:1. Fix: add them`);
      continue;
    }
    const missing = files.filter((f) => !fs.existsSync(path.join(root, f)));
    for (const f of missing) {
      problems.push(`FORMAL_SYNC: ${skill} covers ${f}, which no longer exists at ${loc}. Fix: the file moved or was deleted; update coverage.txt after running /maintain-formal-verification-skill`);
    }
    const drift = driftCommits(root, sync, files.filter((f) => !missing.includes(f)), loc);
    if (drift === null) {
      problems.push(`FORMAL_SYNC: ${skill} sync commit ${sync} is not in this clone at ${loc}. Fix: fetch full history (git fetch --unshallow), or re-sync the model and set a commit that exists`);
      continue;
    }
    const allowed = baseline[skill] ? baseline[skill].drift : 0;
    if (baseline[skill] && !(typeof baseline[skill].reason === "string" && baseline[skill].reason.trim())) {
      problems.push(`FORMAL_SYNC: ${skill} baseline entry needs a reason at ${BASELINE_REL}. Fix: write why the model is allowed to lag`);
    }
    if (drift.length > allowed) {
      const newest = drift.slice(0, 3).map((l) => "    " + l).join("\n");
      problems.push(
        `FORMAL_SYNC: ${skill} covers files that changed in ${drift.length} commits after sync ${sync} (allowed ${allowed}) at ${loc}:1.\n  Newest:\n${newest}\n  ${FIX}`,
      );
    } else if (drift.length < allowed) {
      problems.push(
        `FORMAL_SYNC: ${skill} drift fell to ${drift.length} (baseline ${allowed}) at ${BASELINE_REL}. Fix: lower "drift" to ${drift.length}${drift.length === 0 ? " (or delete the entry)" : ""}`,
      );
    }
  }
  for (const skill of Object.keys(baseline)) {
    if (skill === "comment") continue;
    if (!skills.includes(skill)) problems.push(`FORMAL_SYNC: baseline names ${skill}, which is not a formal skill at ${BASELINE_REL}. Fix: delete the entry`);
  }
  return problems;
}

function checkStaged(root, staged) {
  const problems = [];
  const stagedSet = new Set(staged);
  for (const skill of listSkills(root)) {
    const loc = `${SKILLS_DIR}/${skill}/coverage.txt`;
    const covPath = path.join(root, loc);
    if (!fs.existsSync(covPath)) continue;
    const { files } = parseCoverage(fs.readFileSync(covPath, "utf8"));
    const touched = files.filter((f) => stagedSet.has(f));
    const syncMoved = stagedSet.has(loc) && /^[-+]sync /m.test(git(["diff", "--cached", "-U0", "--", loc], root));
    if (touched.length && !syncMoved) {
      problems.push(
        `FORMAL_SYNC: ${touched[0]} is covered by the ${skill} formal model but the model was not re-synced in this commit (${touched.length} covered file(s) staged) at ${loc}:1. ${FIX}, and stage coverage.txt with this change, its sync line moved to the parent commit`,
      );
    }
  }
  return problems;
}

function main(argv, root = REPO_ROOT) {
  const mode = parseMode(argv);
  const problems = mode === "staged" ? checkStaged(root, listFiles("staged", root)) : checkAll(root);
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, parseCoverage, checkAll, checkStaged, driftCommits };
