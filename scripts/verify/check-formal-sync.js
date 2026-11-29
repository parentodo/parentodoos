#!/usr/bin/env node
"use strict";
// FORMAL_SYNC: a formal model must not silently describe code that has moved on.
//   node scripts/verify/check-formal-sync.js [--staged|--all]
// Each .agents/skills/formal-*/ folder carries coverage.txt: a "sync <sha>" line plus the files the model covers.
//   --all     fail when a covered file changed after the sync sha in a commit made under this check (see below)
//   --staged  fail when a covered file is staged (or moved away) and the staged coverage.txt does not set the sync line
//             to HEAD (the covered-file list is read from the index)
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
// Merges that joined covered changes (code, or code and model) from both sides before the join rule existed. They are old lag whatever their date
// or tree: a rebase with --committer-date-is-author-date keeps an old date, so no date cutoff can name them.
const OLD_JOINED = new Set([
  "6cd0634eea4d259b800477533ae5150cd92ebefc",
  "3bc595902b85662c99745828dc6e37062447fa36",
  "b14df71ddef522d881c730ed919e8a139f08f7b8",
  "4dd6fdf464c9fb94864245bcbf340b4fb281cd10",
]);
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
// The one commit whose object id starts with the written hex. rev-parse would prefer a ref of the same name over a short
// object id; --disambiguate lists objects only.
const syncCommit = (root, sync) => {
  if (!sync || !/^[0-9a-f]{4,40}$/.test(sync)) return null;
  const objects = git(["rev-parse", `--disambiguate=${sync}`], root).split("\n").filter(Boolean);
  const commits = objects.filter((oid) => git(["cat-file", "-t", oid], root).trim() === "commit");
  return commits.length === 1 ? commits[0] : null;
};
const isAncestor = (root, a, b) => {
  try {
    git(["merge-base", "--is-ancestor", a, b], root);
    return true;
  } catch {
    return false;
  }
};
const differs = (root, a, b, paths) => {
  try {
    git(["diff", "--quiet", a, b, "--", ...paths], root);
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

// The paths the model is checked against: the covered files plus the skill folder (model, configs, expected results,
// runner scripts), without coverage.txt and the prose.
const modelPaths = (files, coverageRel) => {
  const dir = path.dirname(coverageRel);
  return [...files, dir, `:(exclude)${coverageRel}`, `:(exclude)${dir}/*.md`];
};

// A commit that changed a covered file AND set the sync line of that skill's coverage.txt to a commit holding the same
// covered files and model as its own parent (its parent, or the parent it had before a rebase onto a base that changed
// none of them), and different from the sync its parent names, is a re-sync, not drift: it attests that the model was re-run on the code it builds on. Any other value
// (an older commit, a longer spelling of the old one, a value moved back in an earlier commit) attests nothing about
// this code. The sync sha cannot name the commit that holds it, so a merge is never a re-sync of itself.
function driftCommits(root, sync, files, coverageRel) {
  const base = syncCommit(root, sync);
  if (!base) return null;
  // --full-history: a side branch that a merge joined is not hidden behind the other parent.
  const lines = git(["log", "--full-history", "--no-merges", "--format=%H %s", `${base}..HEAD`, "--", ...files], root).split("\n").filter(Boolean);
  // A merge is drift when its covered files and model equal no parent's: it joined covered changes from more than one
  // side, one side's code with the other's model, or a conflict was edited by hand. The model was checked against none
  // of these, so a later commit must re-sync to the merge.
  const joined = coverageRel ? modelPaths(files, coverageRel) : files;
  for (const m of git(["log", "--full-history", "--merges", "--format=%H%x00%P%x00%s", `${base}..HEAD`, "--", ...files], root).split("\n").filter(Boolean)) {
    const [sha, parentList, subject] = m.split("\0");
    if (parentList.split(" ").every((p) => differs(root, p, sha, joined))) lines.push(`${sha} ${subject}`);
  }
  if (!coverageRel) return lines;
  return lines.filter((l) => {
    const sha = l.split(" ")[0];
    const parents = git(["rev-list", "--parents", "-n", "1", sha], root).trim().split(" ").slice(1);
    if (parents.length !== 1) return true;
    const at = syncCommit(root, syncAt(show(root, `${sha}:${coverageRel}`)));
    const before = syncCommit(root, syncAt(show(root, `${parents[0]}:${coverageRel}`)));
    return !at || at === before || !(attests(root, at, parents[0], joined) || amendedFrom(root, at, sha, parents[0]));
  });
}

const parentsOf = (root, sha) => git(["rev-list", "--parents", "-n", "1", sha], root).trim().split(" ").slice(1);
// A sync value attests to the code a commit builds on when it names the parent, or a commit with the same covered files
// and model as the parent (the parent before a rebase or cherry-pick onto a base that changed none of them).
const attests = (root, at, parent, joined) => at === parent || !differs(root, at, parent, joined);
// The commit an amend replaced (HEAD when --staged asked for the sync): on the same parent, with the same author and
// author date, which an amend keeps. A sibling from another lane has another author date. It counts only in a commit that
// changes a covered file, because only such a commit claims the model was re-run on its own code.
const author = (root, sha) => git(["show", "-s", "--format=%an%x00%ae%x00%ai", sha], root);
const amendedFrom = (root, at, sha, parent) => parentsOf(root, at).join(" ") === parent && author(root, at) === author(root, sha);

// The commit the drift is counted from. A sync commit that HEAD does not hold is the old copy of a rebased, cherry-picked
// or amended commit. It counts only when the commit that set the line to it is not a merge and attests to its parent (or
// changes a covered file and was amended from the sync commit); the count then starts at that parent. Otherwise null.
function syncBase(root, synced, coverageRel, files) {
  const joined = modelPaths(files, coverageRel);
  if (isAncestor(root, synced, "HEAD")) return synced;
  for (const sha of git(["log", "--full-history", "--format=%H", "HEAD", "--", coverageRel], root).split("\n").filter(Boolean)) {
    if (syncCommit(root, syncAt(show(root, `${sha}:${coverageRel}`))) !== synced) continue;
    const parents = parentsOf(root, sha);
    // a commit or merge that took the line from a parent did not set it
    if (parents.some((p) => syncCommit(root, syncAt(show(root, `${p}:${coverageRel}`))) === synced)) continue;
    if (parents.length !== 1) return null;
    const amended = amendedFrom(root, synced, sha, parents[0]) && differs(root, parents[0], sha, files);
    return attests(root, synced, parents[0], joined) || amended ? parents[0] : null;
  }
  return null;
}

// The drift commits made under the check: their own tree holds CHECK_REL, or their committer date is after guardedSince,
// and they are not one of the OLD_JOINED merges. A cutoff that does not parse guards every commit (fail closed).
function guardedCommits(root, drift, guardedSince = GUARDED_SINCE) {
  if (drift.length === 0) return [];
  const shas = drift.map((l) => l.split(" ")[0]);
  const input = shas.map((h) => `${h}:${CHECK_REL}\n`).join("");
  const answers = execFileSync("git", ["cat-file", "--batch-check"], { cwd: root, input, encoding: "utf8" }).split("\n");
  const times = git(["show", "-s", "--format=%ct", ...shas], root).split("\n");
  const cutoff = Date.parse(guardedSince) / 1000;
  return drift.filter((_, i) => !OLD_JOINED.has(shas[i]) && (!/ missing$/.test(answers[i]) || !(Number(times[i]) <= cutoff)));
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
    const present = files.filter((f) => !missing.includes(f));
    const synced = syncCommit(root, sync);
    if (!synced) {
      problems.push(`FORMAL_SYNC: ${skill} sync commit ${sync} is not in this clone at ${loc}. Fix: fetch full history (git fetch --unshallow), or re-sync the model and set a commit that exists`);
      continue;
    }
    const base = syncBase(root, synced, loc, present);
    if (!base) {
      problems.push(`FORMAL_SYNC: ${skill} sync commit ${sync} is not an ancestor of HEAD, and the commit that set it builds on other covered code or model, so it proves nothing about this history at ${loc}:1. ${FIX}`);
      continue;
    }
    const drift = driftCommits(root, base, present, loc);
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

function checkStaged(root, staged) {
  const problems = [];
  const stagedSet = new Set(staged);
  for (const skill of listSkills(root)) {
    const loc = `${SKILLS_DIR}/${skill}/coverage.txt`;
    // A coverage.txt removed from the index still covers what HEAD's copy lists.
    const text = show(root, `:${loc}`) ?? show(root, `HEAD:${loc}`);
    if (text === null) continue;
    const { sync, files } = parseCoverage(text);
    const touched = files.filter((f) => stagedSet.has(f));
    const head = commitOf(root, "HEAD");
    const resynced = Boolean(head) && show(root, `:${loc}`) !== null && syncCommit(root, sync) === head;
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
  const problems = mode === "staged" ? checkStaged(root, changedPaths({ root, staged: true })) : checkAll(root);
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, parseCoverage, checkAll, checkStaged, driftCommits, guardedCommits, CHECK_REL, GUARDED_SINCE };
