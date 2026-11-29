#!/usr/bin/env node
"use strict";
// FORMAL_SYNC: a formal model must not silently describe code that has moved on.
//   node scripts/verify/check-formal-sync.js [--staged|--all]
// Each .agents/skills/formal-*/ folder carries coverage.txt: a "sync <sha>" line plus the files the model covers.
//   --all     fail when a covered file changed after the sync sha in a commit made under this check (see below)
//   --staged  fail when a covered file is staged and the staged coverage.txt does not move the sync line to a newer
//             ancestor of HEAD (the covered-file list is read from the index)
// A drift commit is made under the check when its own tree holds CHECK_REL or its committer date is after GUARDED_SINCE.
// Such drift went around the check (--no-verify, or a branch forked before the check) and always fails. Other drift is
// old lag: nothing could refuse it, so it passes when formal-sync-baseline.json gives a reason.
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { REPO_ROOT, parseMode, listFiles, git } = require("./lib/repo-files");

const SKILLS_DIR = ".agents/skills";
const BASELINE_REL = "scripts/verify/formal-sync-baseline.json";
const CHECK_REL = "scripts/verify/checks.d/40-formal-sync.sh";
// The committer date of the newest old-lag commit (abf37286, 1d72a209). Any commit made later is guarded wherever it forked:
// rebase and cherry-pick reset the committer date. A date set by hand (GIT_COMMITTER_DATE) is a deliberate bypass, like
// --no-verify; this check stops mistakes, not attackers.
const GUARDED_SINCE = "2026-11-21T08:27:37Z";
// A merge that only joined covered changes from both sides (no hand edit) was not drift before the join rule. The newest
// such merge on dev/build is b14df71d; joined merges committed up to then are old lag whatever their tree holds.
const JOINED_SINCE = "2026-11-27T00:10:25Z";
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

const commitOf = (root, rev) => {
  try {
    return git(["rev-parse", "--verify", "--quiet", `${rev}^{commit}`], root).trim();
  } catch {
    return null;
  }
};
const isAncestor = (root, a, b) => {
  try {
    git(["merge-base", "--is-ancestor", a, b], root);
    return true;
  } catch {
    return false;
  }
};
const differs = (root, a, b, files) => {
  try {
    git(["diff", "--quiet", a, b, "--", ...files], root);
    return false;
  } catch {
    return true;
  }
};
const syncAt = (text) => (text === null ? null : parseCoverage(text).sync);
const show = (root, spec) => {
  try {
    return execFileSync("git", ["show", spec], { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  } catch {
    return null;
  }
};

// A move of the sync line from oldSync to newSync is a re-sync on top of parent when newSync is a commit that parent
// holds and oldSync (if any) is an older commit than newSync. A longer spelling of the same sha, a move back, or a
// value that is no commit is an edit, not a re-sync.
function syncMoved(root, oldSync, newSync, parent) {
  const next = newSync && commitOf(root, newSync);
  if (!next || !isAncestor(root, next, parent)) return false;
  if (!oldSync) return true;
  const prev = commitOf(root, oldSync);
  return Boolean(prev) && prev !== next && isAncestor(root, prev, next);
}

// A commit that changed a covered file AND moved the sync line of that skill's coverage.txt is a re-sync, not drift:
// it attests that the model was re-run for that change. The sync sha cannot name the commit that holds it, so a merge
// is never a re-sync of itself.
function driftCommits(root, sync, files, coverageRel) {
  if (!commitOf(root, sync)) return null;
  // --full-history: a side branch that a merge joined is not hidden behind the other parent.
  const lines = git(["log", "--full-history", "--no-merges", "--format=%H %s", `${sync}..HEAD`, "--", ...files], root).split("\n").filter(Boolean);
  // A merge is drift when its covered files equal no parent's: it joined covered changes from more than one side, or a
  // conflict was edited by hand. The model was checked against neither result, so a later commit must re-sync to it.
  for (const m of git(["log", "--full-history", "--merges", "--format=%H%x00%P%x00%s", `${sync}..HEAD`, "--", ...files], root).split("\n").filter(Boolean)) {
    const [sha, parentList, subject] = m.split("\0");
    if (parentList.split(" ").every((p) => differs(root, p, sha, files))) lines.push(`${sha} ${subject}`);
  }
  if (!coverageRel) return lines;
  return lines.filter((l) => {
    const sha = l.split(" ")[0];
    const parent = git(["rev-list", "--parents", "-n", "1", sha], root).trim().split(" ").slice(1);
    if (parent.length !== 1) return true;
    return !syncMoved(root, syncAt(show(root, `${parent[0]}:${coverageRel}`)), syncAt(show(root, `${sha}:${coverageRel}`)), parent[0]);
  });
}

// The drift merges that only joined covered changes from their parents, with no hand edit in the covered files.
function joinedMerges(root, drift, files) {
  return new Set(
    drift
      .map((l) => l.split(" ")[0])
      .filter((sha) => git(["rev-list", "--parents", "-n", "1", sha], root).trim().split(" ").length > 2)
      .filter((sha) => !git(["show", "--remerge-diff", "--format=", sha, "--", ...files], root).trim()),
  );
}

// The drift commits made under the check: their own tree holds CHECK_REL, or their committer date is after guardedSince.
// A joined merge is made under the check when its committer date is after joinedSince.
// A cutoff that does not parse guards every commit (fail closed).
function guardedCommits(root, drift, guardedSince = GUARDED_SINCE, joined = new Set(), joinedSince = JOINED_SINCE) {
  if (drift.length === 0) return [];
  const shas = drift.map((l) => l.split(" ")[0]);
  const input = shas.map((h) => `${h}:${CHECK_REL}\n`).join("");
  const answers = execFileSync("git", ["cat-file", "--batch-check"], { cwd: root, input, encoding: "utf8" }).split("\n");
  const times = git(["show", "-s", "--format=%ct", ...shas], root).split("\n");
  const cutoff = Date.parse(guardedSince) / 1000;
  const joinedCutoff = Date.parse(joinedSince) / 1000;
  return drift.filter((_, i) =>
    joined.has(shas[i]) ? !(Number(times[i]) <= joinedCutoff) : !/ missing$/.test(answers[i]) || !(Number(times[i]) <= cutoff),
  );
}

const short = (l) => l.slice(0, 8) + l.slice(40);

function checkAll(root, { guardedSince = GUARDED_SINCE, joinedSince = JOINED_SINCE } = {}) {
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
    const present = files.filter((f) => !missing.includes(f));
    const drift = driftCommits(root, sync, present, loc);
    if (drift === null) {
      problems.push(`FORMAL_SYNC: ${skill} sync commit ${sync} is not in this clone at ${loc}. Fix: fetch full history (git fetch --unshallow), or re-sync the model and set a commit that exists`);
      continue;
    }
    if (!isAncestor(root, commitOf(root, sync), "HEAD")) {
      problems.push(`FORMAL_SYNC: ${skill} sync commit ${sync} is not an ancestor of HEAD, so it proves nothing about this history at ${loc}:1. ${FIX}`);
      continue;
    }
    const guarded = guardedCommits(root, drift, guardedSince, joinedMerges(root, drift, present), joinedSince);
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

function checkStaged(root, staged) {
  const problems = [];
  const stagedSet = new Set(staged);
  for (const skill of listSkills(root)) {
    const loc = `${SKILLS_DIR}/${skill}/coverage.txt`;
    const text = show(root, `:${loc}`);
    if (text === null) continue;
    const { sync, files } = parseCoverage(text);
    const touched = files.filter((f) => stagedSet.has(f));
    const head = commitOf(root, "HEAD");
    const resynced = stagedSet.has(loc) && Boolean(head) && syncMoved(root, syncAt(show(root, `HEAD:${loc}`)), sync, head);
    if (touched.length && !resynced) {
      problems.push(
        `FORMAL_SYNC: ${touched[0]} is covered by the ${skill} formal model but the model was not re-synced in this commit (${touched.length} covered file(s) staged) at ${loc}:1. ${FIX}, and stage coverage.txt with this change`,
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
module.exports = { main, parseCoverage, checkAll, checkStaged, driftCommits, guardedCommits, CHECK_REL, GUARDED_SINCE, JOINED_SINCE };
