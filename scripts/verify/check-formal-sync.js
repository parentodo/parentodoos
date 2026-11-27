#!/usr/bin/env node
"use strict";
// FORMAL_SYNC: a formal model must not silently describe code that has moved on.
//   node scripts/verify/check-formal-sync.js [--staged|--all]
// Each .agents/skills/formal-*/ folder carries coverage.txt: a "sync <sha>" line plus the files the model covers.
//   --all     fail when a covered file changed after the sync sha in a commit made under this check (see below)
//   --staged  fail when a covered file is staged (edited, added or deleted) and the sync line of that skill's
//             coverage.txt does not move in the same commit; fail when a skill's coverage.txt is deleted
// A drift commit is made under the check when its own tree holds CHECK_REL or its committer date is after GUARDED_SINCE.
// Such drift went around the check (--no-verify, or a branch forked before the check) and always fails. Other drift is
// old lag: nothing could refuse it, so it passes when formal-sync-baseline.json gives a reason.
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { REPO_ROOT, parseMode, git } = require("./lib/repo-files");
const { changedPaths } = require("./lib/changed-paths");

const SKILLS_DIR = ".agents/skills";
const BASELINE_REL = "scripts/verify/formal-sync-baseline.json";
const CHECK_REL = "scripts/verify/checks.d/40-formal-sync.sh";
// The committer date of the newest old-lag commit (abf37286, 1d72a209). Any commit made later is guarded wherever it forked:
// rebase and cherry-pick reset the committer date. A date set by hand (GIT_COMMITTER_DATE) is a deliberate bypass, like
// --no-verify; this check stops mistakes, not attackers.
const GUARDED_SINCE = "2026-11-21T08:27:37Z";
const FIX = "Fix: run /maintain-formal-verification-skill for this skill, then set the sync line in its coverage.txt to the current parent commit (git rev-parse HEAD), in the commit that changes the covered file (after a merge: in a new commit, because a re-sync inside a merge is not seen)";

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
  // --full-history: a side branch that a merge joined is not hidden behind the other parent.
  const lines = git(["log", "--full-history", "--no-merges", "--format=%H %s", `${sync}..HEAD`, "--", ...files], root).split("\n").filter(Boolean);
  // A merge is drift only when it changes a covered file beyond what its parents brought (a conflict edited by hand).
  for (const m of git(["log", "--full-history", "--merges", "--format=%H %s", `${sync}..HEAD`, "--", ...files], root).split("\n").filter(Boolean)) {
    if (git(["show", "--remerge-diff", "--format=", m.split(" ")[0], "--", ...files], root).trim()) lines.push(m);
  }
  if (!coverageRel) return lines;
  const resynced = new Set(
    git(["log", "--full-history", "--format=%H", "-G^sync ", `${sync}..HEAD`, "--", coverageRel], root).split("\n").filter(Boolean),
  );
  return lines.filter((l) => !resynced.has(l.split(" ")[0]));
}

// The drift commits made under the check: their own tree holds CHECK_REL, or their committer date is after guardedSince.
// A cutoff that does not parse guards every commit (fail closed).
function guardedCommits(root, drift, guardedSince = GUARDED_SINCE) {
  if (drift.length === 0) return [];
  const shas = drift.map((l) => l.split(" ")[0]);
  const input = shas.map((h) => `${h}:${CHECK_REL}\n`).join("");
  const answers = execFileSync("git", ["cat-file", "--batch-check"], { cwd: root, input, encoding: "utf8" }).split("\n");
  const times = git(["show", "-s", "--format=%ct", ...shas], root).split("\n");
  const cutoff = Date.parse(guardedSince) / 1000;
  return drift.filter((_, i) => !/ missing$/.test(answers[i]) || !(Number(times[i]) <= cutoff));
}

const short = (l) => l.slice(0, 8) + l.slice(40);

function checkAll(root, { guardedSince = GUARDED_SINCE } = {}) {
  const problems = [];
  const baselinePath = path.join(root, BASELINE_REL);
  const baseline = fs.existsSync(baselinePath) ? JSON.parse(fs.readFileSync(baselinePath, "utf8")) : {};
  const skills = listSkills(root);
  if (skills.length && !fs.existsSync(path.join(root, CHECK_REL))) {
    problems.push(`FORMAL_SYNC: ${CHECK_REL} is gone, so no commit can count as made under this check at scripts/verify/check-formal-sync.js:1. Fix: set CHECK_REL to the new name of the check`);
    return problems;
  }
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
    const guarded = guardedCommits(root, drift, guardedSince);
    const old = drift.length - guarded.length;
    if (guarded.length) {
      const newest = guarded.slice(0, 3).map((l) => "    " + short(l)).join("\n");
      problems.push(
        `FORMAL_SYNC: ${skill} covers files that changed in ${guarded.length} commit(s) made under this check (its tree held it, or committed after ${guardedSince}), after sync ${sync}, at ${loc}:1.\n  Newest:\n${newest}\n  ${FIX}`,
      );
    }
    const entry = baseline[skill];
    if (old && !(entry && typeof entry.reason === "string" && entry.reason.trim())) {
      problems.push(`FORMAL_SYNC: ${skill} covers files that changed in ${old} commit(s) from before this check, after sync ${sync}, and nothing records why at ${BASELINE_REL}. ${FIX}; or add "${skill}": {"reason": "<why the model may lag>"}`);
    } else if (!old && entry) {
      problems.push(`FORMAL_SYNC: ${skill} no longer lags behind the code at ${BASELINE_REL}. Fix: delete the "${skill}" entry`);
    }
  }
  for (const skill of Object.keys(baseline)) {
    if (skill === "comment") continue;
    if (!skills.includes(skill)) problems.push(`FORMAL_SYNC: baseline names ${skill}, which is not a formal skill at ${BASELINE_REL}. Fix: delete the entry`);
  }
  return problems;
}

// staged: every staged path, deleted ones too. deleted: those of them the commit deletes.
function checkStaged(root, staged, deleted = []) {
  const problems = [];
  const stagedSet = new Set(staged);
  const deletedSet = new Set(deleted);
  for (const skill of listSkills(root)) {
    const loc = `${SKILLS_DIR}/${skill}/coverage.txt`;
    const covPath = path.join(root, loc);
    if (!fs.existsSync(covPath)) {
      if (deletedSet.has(loc)) problems.push(`FORMAL_SYNC: ${skill} loses its coverage.txt in this commit, so nothing says which files its model covers at ${loc}:1. Fix: restore it (git checkout HEAD -- ${loc}), or delete the whole ${SKILLS_DIR}/${skill} folder when the model is retired`);
      continue;
    }
    const { files } = parseCoverage(fs.readFileSync(covPath, "utf8"));
    const touched = files.filter((f) => stagedSet.has(f));
    const gone = touched.filter((f) => deletedSet.has(f)).length;
    const syncMoved = stagedSet.has(loc) && /^[-+]sync /m.test(git(["diff", "--cached", "-U0", "--", loc], root));
    if (touched.length && !syncMoved) {
      problems.push(
        `FORMAL_SYNC: ${touched[0]} is covered by the ${skill} formal model but the model was not re-synced in this commit (${touched.length} covered file(s) staged${gone ? `, ${gone} of them deleted` : ""}) at ${loc}:1. ${FIX}, and stage coverage.txt with this change`,
      );
    }
  }
  return problems;
}

function main(argv, root = REPO_ROOT) {
  const mode = parseMode(argv);
  const stagedPaths = (side) => changedPaths({ root, staged: true, side });
  const problems = mode === "staged" ? checkStaged(root, stagedPaths("all"), stagedPaths("deleted")) : checkAll(root);
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, parseCoverage, checkAll, checkStaged, driftCommits, guardedCommits, CHECK_REL, GUARDED_SINCE };
