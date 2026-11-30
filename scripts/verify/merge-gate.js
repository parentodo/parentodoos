#!/usr/bin/env node
// MERGE-GATE: a merge into dev/build needs a passing gate for its exact tree, sized by
// diff-risk.js: design-only changes need the design gate, calendar code the calendar gate (the full gate and calendar
// oracle tier B), anything else the full gate.
// run-merge-gate.sh runs the gate and records refs/gates/<tier>/<tree>; this file checks it.
//   node scripts/verify/merge-gate.js --staged       a merge being committed on dev/build
//   node scripts/verify/merge-gate.js --all          the commits a push adds to dev/build (pre-push sets
//                                                    PARENTODO_PUSH_REF and PARENTODO_PUSH_BASE for each pushed ref)
//   node scripts/verify/merge-gate.js --plan [base] [head]  print the tier and gate for head (default HEAD) vs base,
//                                                    each STEP line followed by AFTER=<row> when it waits for that row
//   node scripts/verify/merge-gate.js --record <tier>
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { classify, tierOf, afterFor, GATES, RANK } = require("./diff-risk.js");
const { changedPaths, symlinks } = require("./lib/changed-paths.js");
const gateRecord = require("./lib/gate-stamp.js");

const INTEGRATION = "dev/build";

function git(cwd, args, allowFail = false, env = process.env) {
  const result = spawnSync("git", args, { cwd, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) {
    if (allowFail) return null;
    throw new Error("git " + args.join(" ") + " failed: " + result.stderr.trim());
  }
  return result.stdout.trim();
}

const paths = (cwd, a, b) => changedPaths({ root: cwd, from: a + "..." + b });

const gateRef = (tier, tree) => "refs/gates/" + tier + "/" + tree;

// The stamp refs that cover tier for tree, each with what it is (lib/gate-stamp.js): only "stamp" counts. A merge gate
// row trusts no stamp, so under MERGE_GATE=true there is none to count.
function stampStates(cwd, tier, tree) {
  if (process.env.MERGE_GATE === "true") return [];
  return Object.keys(RANK).filter((t) => RANK[t] >= RANK[tier]).map((t) => gateRef(t, tree)).map((ref) => [ref, gateRecord.state(cwd, ref)]);
}
const stamped = (cwd, tier, tree) => stampStates(cwd, tier, tree).some(([, state]) => state === "stamp");

// docs has no gate rows, so it needs no stamp. land-ff.sh asks this for a fast-forward of dev/build.
const gatePassed = (cwd, tier, tree) => tier === "docs" || stamped(cwd, tier, tree);

// A merge whose incoming side is already on origin dev/build is a pull, not a lane landing:
// that code passed MERGE-GATE when it was pushed. Without the remote ref nothing is exempt.
// At push, the remote sha that the push replaces counts too, so a remote not named origin works.
function pulled(cwd, commit, base = "") {
  const remote = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + INTEGRATION], true);
  return [remote, base].some((on) => Boolean(on) && git(cwd, ["merge-base", "--is-ancestor", commit, on], true) !== null);
}

// A conflict resolved inside a merge commit on dev/build puts new content on dev/build that no lane gate saw.
const ON_INTEGRATION_EDIT =
  " If a merge commit on dev/build itself resolved a conflict by keeping both sides' lines, run the gate on dev/build: " +
  "scripts/verify/run-merge-gate.sh --base origin/dev/build on a clean dev/build checkout, then push again. " +
  "Any other edit in that merge cannot stay on dev/build: undo the unpushed merge (git reset --keep HEAD^ when it is the last commit), " +
  "run 'git merge dev/build' in the lane, resolve the conflict there, run the gate in the lane, then merge the lane again.";

function verdict(cwd, label, files, tree, also = "") {
  const { tier, reasons } = classify(files, symlinks(cwd, tree), { cwd, tree });
  if (gatePassed(cwd, tier, tree)) return null;
  const shownAt = (r) => (r.match(/ \(read as (.+) through a symlink\)$/) || [, r.split(": ")[0]])[1];
  const reason = reasons.find((r) => tierOf(shownAt(r)).tier === tier) || reasons[0];
  const where = (reason || files[0] || "MERGE_HEAD").split(":")[0];
  const what = RANK[tier] >= RANK.full ? "changes " + (reason ? reason.split(": ").slice(1).join(": ") : "logic") + " (" + where + ")" : "changes only design files";
  const foreign = stampStates(cwd, tier, tree).filter(([, state]) => state === "foreign").map(([ref]) => ref);
  const notRecorded = foreign.length
    ? foreign.join(", ") + " exists, but no merge gate recorded it: it was made by hand, or by a gate older than the stamp tag (scripts/verify/lib/gate-stamp.js), so it does not count. "
    : "";
  return "MERGE-GATE: " + label + " " + what + ", and no " + tier + " gate passed on this exact tree " + tree.slice(0, 12) + " at " + where + ":1. " + notRecorded +
    "Fix: in the lane worktree, after 'git merge dev/build', run scripts/verify/run-merge-gate.sh (" + GATES[tier].length + " steps: " + GATES[tier].join("; ") + "), then merge or push again. " +
    "If the gate ran on another Mac, run it there with --push and here run: scripts/verify/fetch-gate-stamps.sh." + also;
}

// The gate applies to a dev/build that carries it. A repo without this file (another project's hooks, the test
// repos of the receipt checks) is not judged; a lane cannot opt out, because the file is read from HEAD (dev/build).
const carriesGate = (cwd, rev = "HEAD") => git(cwd, ["cat-file", "-e", rev + ":scripts/verify/merge-gate.js"], true) !== null;

// A direct commit that the pre-commit hook lets onto dev/build (docs or tests only, review-receipt.sh direct-exempt)
// needs no gate either. A missing script counts as not exempt.
const directExempt = (cwd, commit) =>
  spawnSync("bash", ["scripts/review/review-receipt.sh", "direct-exempt", commit], { cwd, encoding: "utf8" }).status === 0;

// run-checks.sh judges a pushed commit in a detached snapshot, so a detached HEAD at the local dev/build tip is dev/build.
function onIntegration(cwd) {
  const branch = git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true);
  if (branch !== null) return branch === INTEGRATION;
  const tip = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/heads/" + INTEGRATION], true);
  return Boolean(tip) && tip === git(cwd, ["rev-parse", "--verify", "--quiet", "HEAD"], true);
}

// pre-merge-commit runs while git may hold the index lock, and write-tree takes that lock, so write from a copy.
function stagedTree(cwd) {
  const index = path.resolve(cwd, process.env.GIT_INDEX_FILE || git(cwd, ["rev-parse", "--git-path", "index"]));
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-"));
  try {
    fs.copyFileSync(index, path.join(scratch, "index"));
    return git(cwd, ["write-tree"], false, { ...process.env, GIT_INDEX_FILE: path.join(scratch, "index") });
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
}

function checkStaged(cwd) {
  if (git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true) !== INTEGRATION || !carriesGate(cwd)) return [];
  // A clean "git merge" deletes MERGE_HEAD before pre-merge-commit and exports GITHEAD_<sha> for each merged head.
  const mergeHead = git(cwd, ["rev-parse", "--verify", "--quiet", "MERGE_HEAD"], true);
  const heads = mergeHead ? [mergeHead] : Object.keys(process.env).map((k) => /^GITHEAD_([0-9a-f]{40,64})$/.exec(k)).filter(Boolean).map((m) => m[1]);
  const incoming = heads.filter((head) => !pulled(cwd, head));
  if (!incoming.length) return [];
  const tree = stagedTree(cwd);
  const v = verdict(cwd, "this merge into dev/build", [...new Set(incoming.flatMap((head) => paths(cwd, "HEAD", head)))], tree);
  return v ? [v] : [];
}

const NO_BASE = "MERGE-GATE: this clone does not know which commits the remote dev/build already has (no upstream and no refs/remotes/origin/" + INTEGRATION + "), so the commits this push adds cannot be listed, at scripts/verify/merge-gate.js:1. Fix: git fetch origin, then push again.";

// Where HEAD (the pushed commit) goes and what the remote has. pre-push names the remote ref and the remote sha of
// each pushed ref, so "git push origin HEAD:dev/build" from a lane worktree or a detached HEAD is judged too. Without
// them (by hand, CI) HEAD is dev/build when it is on it, and the remote is its upstream.
function pushTarget(cwd, env) {
  const ref = env.PARENTODO_PUSH_REF;
  if (ref) {
    if (ref !== "refs/heads/" + INTEGRATION) return null;
    const base = env.PARENTODO_PUSH_BASE || "";
    return { base: base && git(cwd, ["rev-parse", "--verify", "--quiet", base + "^{commit}"], true) };
  }
  if (!onIntegration(cwd)) return null;
  return { base: git(cwd, ["rev-parse", "--verify", "--quiet", "@{upstream}"], true) || git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + INTEGRATION], true) };
}

// Blob of each file at rev ("" for a file rev does not have), for the given files only.
function blobs(cwd, rev, files) {
  const wanted = new Set(files);
  const out = new Map(files.map((f) => [f, ""]));
  if (!files.length) return out;
  for (const entry of (git(cwd, ["ls-tree", "-r", "-z", rev]) || "").split("\0")) {
    const tab = entry.indexOf("\t");
    if (tab !== -1 && wanted.has(entry.slice(tab + 1))) out.set(entry.slice(tab + 1), entry.slice(0, tab).split(" ")[2]);
  }
  return out;
}

// Each merge on the first-parent line is judged on its own tree, with every parent after the first as incoming.
// The other commits on that line (a fast-forward landing of a lane, or direct commits that are not docs or tests
// only) are judged together on the tree of HEAD. When the remote dev/build carries the gate, every commit the push
// adds is judged; otherwise, as at merge time, only commits whose first parent carries it (older landings are not).
// Last, every file that differs between the remote and HEAD must still hold the content of a commit that was judged
// or exempt; any other file (an edit made inside a "merge dev/build into lane" commit, a
// conflict resolution) joins the commits judged on the tree of HEAD (review r3 finding 3).
function checkPush(cwd, env = process.env) {
  const target = pushTarget(cwd, env);
  if (!target) return [];
  const baseGated = Boolean(target.base) && carriesGate(cwd, target.base);
  if (!baseGated && !carriesGate(cwd)) return [];
  if (!target.base) return [NO_BASE];
  const line = (git(cwd, ["rev-list", "--reverse", "--first-parent", "--parents", target.base + "..HEAD"]) || "").split("\n").filter(Boolean).map((l) => l.split(" "));
  const out = [];
  const unmerged = new Set();
  // [rev, files]: content at rev that needs no judging at HEAD. A pulled parent covers nothing: a file equal to the
  // remote is not in paths(base, HEAD), and one equal to an older remote is a revert ("git merge -s ours").
  const covered = [];
  for (const [commit, parent, ...incoming] of line) {
    if (!baseGated && !carriesGate(cwd, parent)) {
      covered.push([commit, paths(cwd, parent, commit)]);
      continue;
    }
    if (!incoming.length) {
      if (directExempt(cwd, commit)) covered.push([commit, paths(cwd, parent, commit)]);
      else for (const file of paths(cwd, parent, commit)) unmerged.add(file);
      continue;
    }
    const landed = incoming.filter((head) => !pulled(cwd, head, target.base));
    if (!landed.length) continue;
    const files = [...new Set(landed.flatMap((head) => paths(cwd, parent, head)))];
    covered.push([commit, files]);
    const v = verdict(cwd, "merge " + commit.slice(0, 12) + " into dev/build", files, git(cwd, ["rev-parse", commit + "^{tree}"]));
    if (v) out.push(v);
  }
  const open = paths(cwd, target.base, "HEAD").filter((file) => !unmerged.has(file));
  if (open.length) {
    const atHead = blobs(cwd, "HEAD", open);
    const cached = covered.map(([rev, files]) => [blobs(cwd, rev, open.filter((f) => files.includes(f))), files]);
    for (const file of open) {
      if (!cached.some(([at]) => at.has(file) && at.get(file) === atHead.get(file))) unmerged.add(file);
    }
  }
  if (unmerged.size) {
    const v = verdict(cwd, "commits on dev/build that came in without a merge (a fast-forward landing, direct commits, or edits made inside a merge commit) up to " + line[line.length - 1][0].slice(0, 12), [...unmerged], git(cwd, ["rev-parse", "HEAD^{tree}"]), ON_INTEGRATION_EDIT);
    if (v) out.push(v);
  }
  return out;
}

module.exports = { checkStaged, checkPush, stamped, gatePassed };

if (require.main === module) {
  const [mode, arg, head = "HEAD"] = process.argv.slice(2);
  const cwd = process.cwd();
  if (mode === "--staged" || mode === "--all") {
    const violations = mode === "--staged" ? checkStaged(cwd) : checkPush(cwd);
    for (const v of violations) console.error(v);
    process.exit(violations.length ? 1 : 0);
  } else if (mode === "--plan") {
    const base = arg || INTEGRATION;
    const { tier, reasons } = classify(paths(cwd, base, head), symlinks(cwd, head), { cwd, tree: head });
    console.log("TIER=" + tier);
    for (const reason of reasons.slice(0, 5)) console.log("REASON=" + reason);
    const after = afterFor(tier);
    for (const step of GATES[tier]) {
      console.log("STEP=" + step);
      if (step in after) console.log("AFTER=" + after[step]);
    }
  } else if (mode === "--record" && RANK[arg] !== undefined) {
    const tree = git(cwd, ["rev-parse", "HEAD^{tree}"]);
    if (!gateRecord.write(cwd, gateRef(arg, tree))) throw new Error("the gate record " + gateRef(arg, tree) + " could not be written");
    console.log("refs/gates/" + arg + "/" + tree);
  } else {
    console.error("usage: merge-gate.js --staged | --all | --plan [base] [head] | --record <docs|design|full|calendar>");
    process.exit(2);
  }
}
