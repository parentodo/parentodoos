#!/usr/bin/env node
// MERGE-GATE: what lands on dev/build needs a passing gate for its exact tree. The tier tool sizes the gate from the
// landing range: t0, t1 or t2 for docs, free tests and listed scripts, design or full for everything else, and
// calendar (the full gate plus calendar oracle tier B) for calendar code, its oracle or its fixtures.
// The base plan's TRACK then picks the gate live: a product range (A) keeps that gate, a harness range (B) runs the
// harness rows, and a mixed range runs the harness rows plus its product rows. A base before TRACK is A; a TRACK value
// that is empty or not A, B or MIXED refuses.
// What the base of the range decides: the tier, the gate kind, which stamps cover it and the rows of a short gate.
// This file reads scripts/verify/risk-tier.js from the base commit with git and runs that copy; a base without the
// tool is T3 with the full gate. No other file takes part in that answer, scripts/review/lib/risk-tier.sh included.
// What still runs as the tree under check holds it: this file, lib/changed-paths.js, diff-risk.js (the design and
// full rows), run-checks.sh, check 74 and the hooks. A lane that rewrites one of those can still lower its own gate.
// That limit is accepted: closing it needs a runner that lives outside the tree.
// run-merge-gate.sh runs the gate and records the stamp; this file checks it. A design or full stamp is
// refs/gates/<kind>/<tree>. A short stamp is refs/gates/<kind>/<tree>/<base sha>: its rows depend on the range.
//   node scripts/verify/merge-gate.js --staged       a merge being committed on dev/build
//   node scripts/verify/merge-gate.js --all          the commits a push adds to dev/build (pre-push sets
//                                                    PARENTODO_PUSH_REF and PARENTODO_PUSH_BASE for each pushed ref)
//   node scripts/verify/merge-gate.js --plan [base]  BASE=<sha>, the tier tool's lines for base..HEAD and the gate's
//                                                    STEP lines, each followed by AFTER=<row> when it waits for that row
//   --delta-plan <parent> [<head>] [--base <base>]   the plan for parent..HEAD against the whole-range gate base..HEAD:
//                                                    the rows to run and the whole-range rows it may skip, or a fallback
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { afterFor, neededRows, GATES, classify, HARNESS_BUILD_ROW, HARNESS_BUILD_NEEDS } = require("./diff-risk.js");
const { changedPaths, symlinks } = require("./lib/changed-paths.js");
const gateRecord = require("./lib/gate-stamp.js");
const impact = require("./lib/impact-manifest.js");

const INTEGRATION = "dev/build";
const TIER_TOOL = "scripts/verify/risk-tier.js";
const SHORT = ["t0", "t1", "t2"];
// A harness landing runs the harness rows and its stamp is range-bound like a short one, refs/gates/harness/<tree>/<base>.
const KINDS = [...SHORT, "design", "full", "calendar", "harness"];
const RANGE_BOUND = SHORT.concat("harness");
const TRACKS = ["A", "B", "MIXED"];
// The kinds a stamp of each gate must name: risk-tier.js COVERS, spelled here so this file needs no copy of the tier
// tool to answer it (the base plan carries the same answer in ACCEPTS=; this table is for a raise and for land-ff).
// A harness stamp covers only a harness gate.
const ACCEPTS = { t0: SHORT.concat("full", "calendar"), t1: ["t1", "t2", "full", "calendar"], t2: ["t2", "full", "calendar"], design: ["design", "full", "calendar"], full: ["full", "calendar"], calendar: ["calendar"], harness: ["harness"] };

// The paths a delta may not change: the gate's own trust chain and the policy or agent configuration that decides how
// every check runs. A test or fixture of the gate is data a harness row needs, not the selector itself.
const DELTA_TRUST = /^(scripts\/verify\/|scripts\/build\/|\.githooks\/|functions\/tools\/)/;
const DELTA_DATA = /\.(test|fixture)\.js$/;
const DELTA_POLICY = /^(docs\/agents\/|docs\/\.obsidian\/)|(^|\/)(skills|hooks|\.claude|\.agents)\/|(^|\/)(AGENTS|CLAUDE)[^/]*\.md$|^README\.md$|^GLOSSARY\.md$/;
const oneLine = (text) => String(text || "").replace(/\s*\n\s*/g, " ");

// Why the delta may not narrow, or null when it may. The plan's token and track come from the parent's tier tool; the
// paths and symlinks from the range the delta adds.
function deltaForbidden({ paths = [], tokens = [], track = "A", links = [] } = {}) {
  if (tokens.includes("unknown")) return "the delta plan names an unknown path, a gitlink or a case clash";
  if (track !== "A") return "the delta plan is a harness change (track " + track + ")";
  const linked = new Set(links);
  for (const file of paths) {
    if (linked.has(file)) return "the delta changes a symlink: " + file;
    if (DELTA_TRUST.test(file) && !DELTA_DATA.test(file)) return "the delta changes the gate's trust chain: " + file;
    if (DELTA_POLICY.test(file)) return "the delta changes policy or agent configuration: " + file;
  }
  return null;
}

function git(cwd, args, allowFail = false, env = process.env) {
  const result = spawnSync("git", args, { cwd, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) {
    if (allowFail) return null;
    throw new Error("git " + args.join(" ") + " failed: " + result.stderr.trim());
  }
  return result.stdout.trim();
}

const paths = (cwd, a, b) => changedPaths({ root: cwd, from: a + "..." + b });
const treeOf = (cwd, rev) => git(cwd, ["rev-parse", rev + "^{tree}"]);

// The plan lines of base..head from the tier tool as base holds it, or the reason there are none. A replace ref is
// local state that would swap the base's tool for another blob, so git reads without them.
function basePlan(cwd, base, head) {
  const options = { cwd, env: { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" }, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 };
  const tool = spawnSync("git", ["cat-file", "blob", base + ":" + TIER_TOOL], options);
  if (tool.status !== 0) return { lines: [], why: "The base " + base.slice(0, 12) + " has no tier tool (" + TIER_TOOL + ")." };
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-tier-"));
  try {
    fs.writeFileSync(path.join(scratch, "risk-tier.js"), tool.stdout);
    const run = spawnSync(process.execPath, [path.join(scratch, "risk-tier.js"), "--plan", base, head], options);
    if (run.status === 0 && /^TIER=T[0-3]\nTOKENS=/.test(run.stdout)) return { lines: run.stdout.split("\n").filter(Boolean), why: "" };
    return { lines: [], why: "The tier tool of the base " + base.slice(0, 12) + " gave no verdict." };
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
}

// A short gate must not hide what diff-risk.js knows about a changed doc: a doc a test reads needs the full gate, and a
// doc that a symlink makes a view of calendar code needs the calendar gate (CALENDAR_PATHS, testReaders, reached). Those
// paths are docs, the only non-test paths a short gate covers, so classify them and raise the gate. Tests keep their
// short gate: classify rates every test full, and a free test is what t1 exists for.
function raiseForDocs(cwd, base, head, plan) {
  const docs = changedPaths({ root: cwd, from: base + ".." + head }).filter((file) => /^docs\//.test(file));
  if (!docs.length || plan.gate === "calendar") return;
  const raised = classify(docs, symlinks(cwd, head), { cwd, tree: head });
  const target = { design: "design", full: "full", calendar: "calendar" }[raised.tier];
  if (!target) return;
  // Raise only when the doc's tier outranks the tool's gate, joined as risk-tier.js joins gates: calendar wins; a design
  // gate with a test gate is full (the design rows run no script test); a full gate already runs every row.
  const next = target === "calendar" ? "calendar" : target === "full" ? (SHORT.includes(plan.gate) || plan.gate === "design" ? "full" : null) : plan.gate === "t0" ? "design" : SHORT.includes(plan.gate) ? "full" : null;
  if (!next || next === plan.gate) return;
  plan.tier = "T3";
  plan.gate = next;
  plan.accepts = ACCEPTS[plan.gate];
  plan.steps = GATES[plan.gate];
  plan.reason = (raised.reasons[0] || "a changed doc needs the " + plan.gate + " gate") + " (the tier tool rated only docs)";
  plan.lines = plan.lines.filter((line) => !line.startsWith("STEP=")).map((line) => (line.startsWith("TIER=") ? "TIER=T3" : line.startsWith("GATE=") ? "GATE=" + plan.gate : line.startsWith("ACCEPTS=") ? "ACCEPTS=" + plan.accepts.join(",") : line.startsWith("REASON=") ? "REASON=" + plan.reason : line));
}

const harnessRows = (baseSha, changed = []) => {
  const rows = GATES.harness.map((row) => row.replace("{base}", baseSha));
  if (changed.some((file) => HARNESS_BUILD_NEEDS.test(file))) rows.push(HARNESS_BUILD_ROW);
  return rows;
};

// The gate each track runs. A is the identity: the tier tool's product gate stands. B runs the harness rows and, when it
// touches the build orchestration, the unit build. MIXED keeps the product rows it computed and runs the harness rows
// before them.
const TRACK_PLANS = {
  A: () => {},
  B: (plan, baseSha, changed) => {
    plan.gate = "harness";
    plan.accepts = ACCEPTS.harness;
    plan.steps = harnessRows(baseSha, changed);
  },
  MIXED: (plan, baseSha, changed) => {
    plan.gate = "harness";
    plan.accepts = ACCEPTS.harness;
    plan.steps = [...new Set([...harnessRows(baseSha, changed), ...plan.steps])];
  },
};

// The plan's printed lines must name the gate the plan runs, not the tier tool's answer it replaced.
function applyTrack(plan, baseSha, changed) {
  TRACK_PLANS[plan.track](plan, baseSha, changed);
  if (plan.track === "A") return;
  plan.lines = plan.lines.filter((line) => !line.startsWith("STEP=")).map((line) =>
    line.startsWith("GATE=") ? "GATE=" + plan.gate
      : line.startsWith("ACCEPTS=") ? "ACCEPTS=" + plan.accepts.join(",")
        : line.startsWith("REASON=") ? "REASON=" + plan.reason
          : line.startsWith("TRACK=") ? "TRACK=" + plan.track : line);
}

const invalidTrack = (base, track) =>
  "MERGE-GATE: the base plan of " + base.slice(0, 12) + " names the track '" + track + "', which is not A, B or MIXED, at scripts/verify/merge-gate.js:1. " +
  "Fix: make scripts/verify/risk-tier.js print TRACK=A, B or MIXED for this range, or restore that tool at the base.";

// What base..head needs. Anything the base's tool does not say stays at the full gate. manifest: build the impact
// evidence too. Admission paths (checkStaged, checkPush) leave it off, so no selector or manifest runs before a landing.
function planOf(cwd, base, head, { manifest = false } = {}) {
  // The manifest names commits, not a ref: resolve HEAD and a branch name once, and judge the same pair.
  const baseSha = git(cwd, ["rev-parse", "--verify", "--quiet", base + "^{commit}"], true) || base;
  const headSha = git(cwd, ["rev-parse", "--verify", "--quiet", head + "^{commit}"], true) || head;
  const { lines, why } = basePlan(cwd, baseSha, headSha);
  const plan = { tier: "T3", gate: "full", track: "A", trackLine: false, accepts: ["full"], reason: why, steps: [], where: "", empty: false, lines: [] };
  for (const line of lines) {
    plan.lines.push(line);
    const value = line.slice(line.indexOf("=") + 1);
    if (line.startsWith("TIER=")) plan.tier = value;
    else if (line.startsWith("TRACK=")) {
      plan.track = value;
      plan.trackLine = true;
    } else if (line.startsWith("GATE=") && KINDS.includes(value)) plan.gate = value;
    else if (line.startsWith("ACCEPTS=")) plan.accepts = value.split(",").filter((kind) => KINDS.includes(kind));
    else if (line.startsWith("REASON=")) plan.reason = value;
    else if (line === "TOKENS=") plan.empty = true;
    else if (line.startsWith("STEP=")) plan.steps.push(value);
    else if (line.startsWith("HIT=") && !plan.where) plan.where = value.slice(0, value.lastIndexOf(" "));
  }
  // A base tool before TRACK prints none; A keeps the old admission behavior for every product landing. A TRACK line it
  // does print must name A, B or MIXED, or nothing runs: no row filtering or manifest on a plan no gate can run.
  if (plan.trackLine && !TRACKS.includes(plan.track)) {
    plan.invalid = invalidTrack(baseSha, plan.track);
    return plan;
  }
  if (!SHORT.includes(plan.gate)) plan.steps = GATES[plan.gate] || [];
  plan.empty = plan.empty && plan.tier === "T0";
  // A harness range holds no doc an earlier tier underrated: its rows ignore the product gate entirely.
  if (!plan.empty && plan.track !== "B") raiseForDocs(cwd, base, head, plan);
  // A row whose paths the range leaves untouched falls out of the plan: its inputs, and so its verdict, are what an
  // earlier landing already gated. A short gate's rows come from the tier tool and are already its own.
  const changed = changedPaths({ root: cwd, from: baseSha + ".." + headSha });
  if (!SHORT.includes(plan.gate)) plan.steps = neededRows(plan.steps, changed);
  applyTrack(plan, baseSha, changed);
  // The impact target manifest is evidence, never admission: the CLI asks for it explicitly, and a tool that cannot
  // build it leaves the admission plan as it was.
  if (manifest) {
    try {
      const built = impact.build({ root: cwd, base: baseSha, head: headSha, tree: treeOf(cwd, headSha), tier: plan.tier, gate: plan.gate, track: plan.track, rows: plan.steps, changed });
      plan.impact = built.sha;
      plan.manifest = built.manifest;
    } catch {
      plan.impact = null;
    }
  }
  return plan;
}

const stampRef = (kind, tree, base) => "refs/gates/" + kind + "/" + tree + (RANGE_BOUND.includes(kind) ? "/" + base : "");
// The kinds whose stamp is present on tree for a range from base. Any kind counts as present; whether it covers the
// gate is a separate question, asked by deltaPlan.
const stampsOnTree = (cwd, tree, base) => KINDS.filter((kind) => gateRecord.state(cwd, stampRef(kind, tree, base)) === "stamp");

// The rows of the whole-range plan and of the delta's own gate that the delta plan drops, with the reason each drops.
function skippedRows(delta, whole, parentStamp) {
  const running = new Set(delta.steps);
  const seen = new Set();
  const out = [];
  const add = (row, reason) => {
    if (running.has(row) || seen.has(row)) return;
    seen.add(row);
    out.push({ row, reason });
  };
  for (const row of GATES[delta.gate] || []) add(row, "the delta leaves its inputs untouched");
  for (const row of whole.steps) add(row, "the delta's " + delta.tier + " gate does not run it; the parent stamp " + parentStamp + " covers the parent tree");
  return out;
}

// What parent..head may run against the whole-range gate base..head. A narrowed run reuses the parent's passing stamp
// and runs the delta plan's rows; a fallback runs the whole-range plan, and never a short gate. The parent's copy of
// this file and of diff-risk.js answers, so a head cannot lower its own selection.
function deltaPlanUnchecked(cwd, parentRev, head = "HEAD", baseRev = INTEGRATION) {
  const parent = git(cwd, ["rev-parse", "--verify", "--quiet", parentRev + "^{commit}"], true);
  if (!parent) return { error: "DELTA: " + parentRev + " is not a commit here. Fix: git fetch, or name the gated parent commit." };
  const headSha = git(cwd, ["rev-parse", "--verify", "--quiet", head + "^{commit}"], true);
  if (!headSha) return { error: "DELTA: '" + head + "' is not a commit here, at scripts/verify/merge-gate.js:1. Fix: name the head to judge, or omit it for HEAD." };
  if (parent === headSha) {
    return { error: "DELTA: the parent " + parent + " is the head, so parent..HEAD is empty. Fix: name the gated parent commit before the delta, or run the full gate: scripts/verify/run-merge-gate.sh --base dev/build." };
  }
  if (git(cwd, ["merge-base", "--is-ancestor", parent, headSha], true) === null) {
    return { error: "DELTA: the parent " + parent + " is not an ancestor of HEAD, so parent..HEAD is not a delta. Fix: run the gate over base..HEAD instead: scripts/verify/run-merge-gate.sh --base dev/build." };
  }
  const base = git(cwd, ["rev-parse", "--verify", "--quiet", baseRev + "^{commit}"], true);
  if (!base) return { error: "DELTA: " + baseRev + " is not a commit here. Fix: git fetch, or name the base the lane branched from." };
  if (git(cwd, ["merge-base", "--is-ancestor", base, parent], true) === null) {
    return { error: "DELTA: " + baseRev + " is not an ancestor of the parent " + parent + ", so the parent is not inside base..HEAD. Fix: name the base the lane branched from." };
  }
  const tree = treeOf(cwd, parent);
  const kinds = stampsOnTree(cwd, tree, base);
  if (!kinds.length) {
    return { error: "DELTA: the parent " + parent + " has no passing gate stamp on its tree " + tree + ". Fix: gate the parent first, or run the full gate: scripts/verify/run-merge-gate.sh --base dev/build." };
  }
  const whole = planOf(cwd, base, headSha);
  if (whole.invalid) return { error: whole.invalid };
  const wholeGate = whole.gate;
  const covering = kinds.find((kind) => (ACCEPTS[wholeGate] || []).includes(kind));
  const parentStamp = stampRef(covering || kinds[0], tree, base);
  const delta = planOf(cwd, parent, headSha);
  const changed = changedPaths({ root: cwd, from: parent + ".." + headSha });
  const tokenLine = delta.lines.find((line) => line.startsWith("TOKENS="));
  const tokens = tokenLine ? tokenLine.slice("TOKENS=".length).split(",").filter(Boolean) : [];
  const links = [...new Set([...symlinks(cwd, parent), ...symlinks(cwd, headSha)].map((link) => link.rel))];
  let fallback = null;
  if (!delta.lines.length) fallback = "the delta plan could not be computed: the tier tool of the parent " + parent.slice(0, 12) + " gave no verdict";
  else if (delta.invalid) fallback = "the delta plan is invalid: " + delta.invalid;
  else {
    const forbidden = deltaForbidden({ paths: changed, tokens, track: delta.track, links });
    if (forbidden) fallback = forbidden;
    else if (!covering) fallback = "the parent stamp " + parentStamp + " does not cover the " + wholeGate + " gate";
  }
  const run = fallback ? whole : delta;
  const stampBase = fallback ? base : parent;
  if (fallback && SHORT.includes(run.gate)) {
    run.gate = "full";
    run.accepts = ACCEPTS.full;
    run.steps = GATES.full;
    run.track = "A";
    run.reason = (run.reason ? run.reason + " " : "") + "The fallback runs the full rows, because a delta fallback never runs a short gate.";
  }
  const gateRows = GATES[run.gate] || [];
  const after = afterFor(run.gate);
  run.after = Object.fromEntries(Object.entries(after).filter(([row, awaited]) => run.steps.includes(row) && !(gateRows.includes(awaited) && !run.steps.includes(awaited))));
  const skipped = fallback ? [] : skippedRows(delta, whole, parentStamp);
  return {
    base, parent, head: headSha, tree, parentStamp, wholeGate, fallback,
    tier: run.tier, gate: run.gate, accepts: run.accepts || ACCEPTS[run.gate] || [], track: run.track,
    reason: oneLine(run.reason), tokens, steps: run.steps, after: run.after, skipped, stampBase,
  };
}

// The delta's git reads run with replace refs off; the caller's value is restored after this synchronous call.
function deltaPlan(cwd, parentRev, head = "HEAD", baseRev = INTEGRATION) {
  const saved = process.env.GIT_NO_REPLACE_OBJECTS;
  process.env.GIT_NO_REPLACE_OBJECTS = "1";
  try { return deltaPlanUnchecked(cwd, parentRev, head, baseRev); }
  finally {
    if (saved === undefined) delete process.env.GIT_NO_REPLACE_OBJECTS; else process.env.GIT_NO_REPLACE_OBJECTS = saved;
  }
}

// A ref on its own is no stamp: gate-stamp.js reads "stamp" only for the annotated tag the gate wrote for this exact
// ref, "foreign" for anything else, and "none" under MERGE_GATE (a gate row trusts no stamp). rev-parse would also
// find a branch named refs/gates/<tier>/<tree> (refs/heads/refs/gates/...), which anyone can make.
const covered = (cwd, kinds, tree, base) => kinds.some((kind) => gateRecord.state(cwd, stampRef(kind, tree, base)) === "stamp");

/** Records that the gate of this kind passed on HEAD's tree for the range that starts at base. track: A, B or MIXED.
 *  extra.delta ({ parent, stamp }) names the gated parent a delta run reused; the tag carries both. */
function recordStamp(cwd, kind, base, manifest = null, skipped, track, extra = {}) {
  if (!KINDS.includes(kind)) throw new Error("merge-gate.js: '" + kind + "' is not a gate kind (" + KINDS.join(", ") + ")");
  const chosen = track === undefined ? (kind === "harness" ? "B" : "A") : track;
  if (!TRACKS.includes(chosen)) throw new Error("merge-gate.js: '" + chosen + "' is not a track (A, B or MIXED)");
  // A product gate serves track A only; the harness gate serves B and MIXED.
  if (kind === "harness" ? !["B", "MIXED"].includes(chosen) : chosen !== "A") {
    throw new Error("merge-gate.js: the " + kind + " gate takes " + (kind === "harness" ? "track B or MIXED" : "track A") + ", not " + chosen);
  }
  // A harness record describes what ran: without the manifest its impact sha is missing, so it would not be a stamp.
  if (kind === "harness" && !manifest) throw new Error("merge-gate.js: a harness record needs an impact manifest");
  const tree = treeOf(cwd, "HEAD");
  const ref = stampRef(kind, tree, base);
  const meta = { track: chosen };
  if (manifest) {
    const written = impact.write(cwd, kind, tree, base, manifest);
    if (!written) throw new Error("the impact manifest of " + ref + " could not be written");
    meta.impact = written.sha;
  }
  if (skipped !== undefined) meta.skipped = [...skipped].sort();
  if (extra && extra.delta !== undefined) meta.delta = extra.delta;
  if (!gateRecord.write(cwd, ref, "HEAD", meta)) throw new Error("the gate record " + ref + " could not be written");
  return ref;
}

// land-ff.sh asks this for a fast-forward landing of dev/build: does a stamp of a kind that covers this gate exist on
// this tree, for a range that starts at base (a short stamp names its base). The covering kinds are the tier tool's
// ACCEPTS answer for the gate (risk-tier.js COVERS), so a calendar stamp covers full, design, t2, t1 and t0, and a full
// stamp does not cover calendar. A range that changes no file needs no stamp.
const gatePassed = (cwd, gate, tree, base = "", empty = false) => empty || covered(cwd, ACCEPTS[gate] || [gate], tree, base);

// A merge whose incoming side is already on origin dev/build is a pull, not a lane landing:
// that code passed MERGE-GATE when it was pushed. Without the remote ref nothing is exempt.
// At push, the remote sha that the push replaces counts too, so a remote not named origin works.
function pulled(cwd, commit, base = "") {
  const remote = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + INTEGRATION], true);
  return [remote, base].some((on) => Boolean(on) && git(cwd, ["merge-base", "--is-ancestor", commit, on], true) !== null);
}

// A conflict resolved inside a merge commit on dev/build puts new content on dev/build that no lane gate saw.
const onIntegrationEdit = (base) =>
  " If a merge commit on dev/build itself resolved a conflict by keeping both sides' lines, run the gate on dev/build: " +
  "scripts/verify/run-merge-gate.sh --base " + base + " on a clean dev/build checkout, then push again. " +
  "Any other edit in that merge cannot stay on dev/build: undo the unpushed merge (git reset --keep HEAD^ when it is the last commit), " +
  "run 'git merge dev/build' in the lane, resolve the conflict there, run the gate in the lane, then merge the lane again.";

// base..head is what lands, and tree is what it leaves on dev/build. A range that changes no file needs no gate.
function verdict(cwd, label, base, head, tree, also = "") {
  const plan = planOf(cwd, base, head);
  if (plan.invalid) return plan.invalid;
  if (plan.empty || covered(cwd, plan.accepts, tree, base)) return null;
  const rangeBound = RANGE_BOUND.includes(plan.gate);
  // Name the gate's own kinds in the Fix hint; calendar covers the lower gates but is never the direct fix for one.
  const named = plan.gate === "calendar" ? plan.accepts : plan.accepts.filter((kind) => kind !== "calendar");
  return "MERGE-GATE: " + label + " is " + plan.tier + " and needs the " + plan.gate + " gate: " + plan.reason + " No " + named.join(" or ") + " gate passed on this exact tree " + tree.slice(0, 12) +
    (rangeBound ? " for the range from " + base.slice(0, 12) : "") + " at " + (plan.where || "scripts/verify/merge-gate.js") + ":1. " +
    "Fix: in the lane worktree, after 'git merge dev/build', run scripts/verify/run-merge-gate.sh --base " + base + " (" + plan.steps.length + " steps: " + plan.steps.join("; ") + "), then merge or push again. " +
    "If the gate ran on another Mac, run it there with --push and here run: scripts/verify/fetch-gate-stamps.sh." + also;
}

// The gate applies to a dev/build that carries it. A repo without this file (another project's hooks, the test
// repos of the receipt checks) is not judged; a lane cannot opt out, because the file is read from HEAD (dev/build).
const carriesGate = (cwd, rev = "HEAD") => git(cwd, ["cat-file", "-e", rev + ":scripts/verify/merge-gate.js"], true) !== null;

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

const WHO = { GIT_AUTHOR_NAME: "merge-gate", GIT_AUTHOR_EMAIL: "merge-gate@localhost", GIT_COMMITTER_NAME: "merge-gate", GIT_COMMITTER_EMAIL: "merge-gate@localhost" };

function checkStaged(cwd) {
  if (git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true) !== INTEGRATION || !carriesGate(cwd)) return [];
  // A clean "git merge" deletes MERGE_HEAD before pre-merge-commit and exports GITHEAD_<sha> for each merged head.
  const mergeHead = git(cwd, ["rev-parse", "--verify", "--quiet", "MERGE_HEAD"], true);
  const heads = mergeHead ? [mergeHead] : Object.keys(process.env).map((k) => /^GITHEAD_([0-9a-f]{40,64})$/.exec(k)).filter(Boolean).map((m) => m[1]);
  if (heads.every((head) => pulled(cwd, head))) return [];
  // The commit this merge is about to make, so the range judged here is the one a push judges later: first parent..merge.
  const tree = stagedTree(cwd);
  const first = git(cwd, ["rev-parse", "HEAD"]);
  const merge = git(cwd, ["commit-tree", tree, "-p", first, "-m", "staged merge"], false, { ...process.env, ...WHO });
  const v = verdict(cwd, "this merge into dev/build", first, merge, tree);
  return v ? [v] : [];
}

const NO_BASE = "MERGE-GATE: this clone does not know which commits the remote dev/build already has (no upstream and no refs/remotes/origin/" + INTEGRATION + "), so the commits this push adds cannot be listed, at scripts/verify/merge-gate.js:1. Fix: git fetch origin, then push again.";

// Where HEAD (the pushed commit) goes and what the remote has. pre-push names the remote ref and the remote sha of
// each pushed ref, so "git push origin HEAD:dev/build" from a lane worktree or a detached HEAD is judged too. Without
// them (by hand, CI) HEAD is dev/build when it is on it, and the remote is its upstream. A gate row is not a push:
// on dev/build it runs before the stamp it would be asked for exists (PARENTODO_GATE_ROW, set by the short gate's rows).
function pushTarget(cwd, env) {
  const ref = env.PARENTODO_PUSH_REF;
  if (ref) {
    if (ref !== "refs/heads/" + INTEGRATION) return null;
    const base = env.PARENTODO_PUSH_BASE || "";
    return { base: base && git(cwd, ["rev-parse", "--verify", "--quiet", base + "^{commit}"], true) };
  }
  if (env.PARENTODO_GATE_ROW === "1" || !onIntegration(cwd)) return null;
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

const DIRECT = "commits on dev/build that came in without a merge (a fast-forward landing, direct commits, or edits made inside a merge commit) up to ";

// Each merge on the first-parent line that lands a lane is judged on its own range, first parent..merge, and its own
// tree. The commits with one parent on that line (a fast-forward landing of a lane, direct commits) are judged as
// runs, never one by one: a run is rated on its whole range and needs the gate of that range on the tree of its
// tip. A run starts after the landing merge before it, and the first run starts at the remote dev/build; when the
// remote is not under its last commit (a lane that merged dev/build into itself), the run ends at the pull that
// brings it in. No commit is exempt: a direct docs commit needs the t0 gate and a direct app test commit the full gate.
// When the remote dev/build carries the gate, every commit the push adds is judged; otherwise, as at merge time, only
// commits whose first parent carries it (older landings are not).
// Last, every file that differs between the remote and HEAD must still hold the content of a commit that was judged;
// any other file (an edit made inside a "merge dev/build into lane" commit, a conflict resolution) makes the whole
// push range one more landing, judged on the tree of HEAD (review r3 finding 3).
function checkPush(cwd, env = process.env) {
  const target = pushTarget(cwd, env);
  if (!target) return [];
  const baseGated = Boolean(target.base) && carriesGate(cwd, target.base);
  if (!baseGated && !carriesGate(cwd)) return [];
  if (!target.base) return [NO_BASE];
  const line = (git(cwd, ["rev-list", "--reverse", "--first-parent", "--parents", target.base + "..HEAD"]) || "").split("\n").filter(Boolean).map((l) => l.split(" "));
  const out = new Set();
  // [rev, files]: content at rev that needs no judging at HEAD. A pulled parent covers nothing: a file equal to the
  // remote is not in paths(base, HEAD), and one equal to an older remote is a revert ("git merge -s ours").
  const judged = [];
  const judge = (label, base, head, also) => {
    judged.push([head, paths(cwd, base, head)]);
    const v = verdict(cwd, label, base, head, treeOf(cwd, head), also);
    if (v) out.add(v);
  };
  const runs = [];
  let run = null;
  let landing = null;
  for (const [commit, parent, ...incoming] of line) {
    if (!baseGated && !carriesGate(cwd, parent)) {
      judged.push([commit, paths(cwd, parent, commit)]);
      continue;
    }
    if (!incoming.length) {
      if (!run) runs.push((run = { start: landing || (baseGated ? target.base : parent), first: !landing }));
      run.last = run.end = commit;
      continue;
    }
    if (incoming.every((head) => pulled(cwd, head, target.base))) {
      if (run) run.end = commit;
      continue;
    }
    run = null;
    landing = commit;
    judge("merge " + commit.slice(0, 12) + " into dev/build", parent, commit);
  }
  for (const { start, first, last, end } of runs) {
    const tip = first && git(cwd, ["merge-base", "--is-ancestor", start, last], true) === null ? end : last;
    judge(DIRECT + tip.slice(0, 12), start, tip, onIntegrationEdit(start));
  }
  const open = paths(cwd, target.base, "HEAD");
  if (open.length) {
    const atHead = blobs(cwd, "HEAD", open);
    const cached = judged.map(([rev, files]) => blobs(cwd, rev, open.filter((f) => files.includes(f))));
    if (open.some((file) => !cached.some((at) => at.has(file) && at.get(file) === atHead.get(file)))) {
      const head = git(cwd, ["rev-parse", "HEAD"]);
      const v = verdict(cwd, DIRECT + head.slice(0, 12), target.base, head, treeOf(cwd, head), onIntegrationEdit(target.base));
      if (v) out.add(v);
    }
  }
  return [...out];
}

module.exports = { checkStaged, checkPush, planOf, deltaPlan, deltaForbidden, stampsOnTree, recordStamp, covered, gatePassed, SHORT, KINDS, ACCEPTS };

if (require.main === module) {
  const [mode, arg, head = "HEAD"] = process.argv.slice(2);
  const cwd = process.cwd();
  if (mode === "--staged" || mode === "--all") {
    const violations = mode === "--staged" ? checkStaged(cwd) : checkPush(cwd);
    for (const v of violations) console.error(v);
    process.exit(violations.length ? 1 : 0);
  } else if (mode === "--delta-plan") {
    const args = process.argv.slice(2);
    let parentRev = null;
    let headRev = "HEAD";
    let baseRev = INTEGRATION;
    for (let i = 1; i < args.length; i++) {
      if (args[i] === "--base") baseRev = args[++i];
      else if (parentRev === null) parentRev = args[i];
      else headRev = args[i];
    }
    if (!parentRev) {
      console.error("usage: merge-gate.js --delta-plan <parent> [<head>] [--base <base>]");
      process.exit(2);
    }
    const plan = deltaPlan(cwd, parentRev, headRev, baseRev);
    if (plan.error) {
      console.error(plan.error);
      process.exit(2);
    }
    console.log("BASE=" + plan.base);
    console.log("TIER=" + plan.tier);
    console.log("TOKENS=" + plan.tokens.join(","));
    console.log("TRACK=" + plan.track);
    console.log("REASON=" + plan.reason);
    console.log("GATE=" + plan.gate);
    console.log("ACCEPTS=" + plan.accepts.join(","));
    console.log("DELTA-PARENT=" + plan.parent);
    console.log("DELTA-STAMP=" + plan.parentStamp);
    // The record names the whole-range gate it did (or could not) cover; the plan protocol carries it so the manifest
    // does not have to recompute the whole plan.
    console.log("DELTA-WHOLE-GATE=" + plan.wholeGate);
    if (plan.fallback) console.log("DELTA-FALLBACK=" + oneLine(plan.fallback));
    for (const skip of plan.skipped) {
      console.log("SKIP-ROW=" + skip.row);
      console.log("SKIP-WHY=" + oneLine(skip.reason));
    }
    for (const step of plan.steps) {
      console.log("STEP=" + step);
      if (step in plan.after) console.log("AFTER=" + plan.after[step]);
    }
  } else if (mode === "--plan") {
    const name = arg || INTEGRATION;
    const base = git(cwd, ["rev-parse", "--verify", "--quiet", name + "^{commit}"], true);
    if (!base || git(cwd, ["merge-base", "--is-ancestor", base, "HEAD"], true) === null) {
      console.error("MERGE-GATE: " + name + " is " + (base ? "not part of HEAD, so base..HEAD is not what would land" : "not a commit here") + ", at scripts/verify/merge-gate.js:1. Fix: " + (base ? "git merge " + name : "git fetch") + ", then rerun.");
      process.exit(2);
    }
    const headRev = git(cwd, ["rev-parse", "--verify", "--quiet", head + "^{commit}"], true);
    if (!headRev) {
      console.error("MERGE-GATE: '" + head + "' is not a commit here, at scripts/verify/merge-gate.js:1. Fix: name the head to judge, or omit it for HEAD.");
      process.exit(2);
    }
    // --plan is advisory evidence for the checkout's HEAD; admission (checkStaged, checkPush) never builds it.
    const plan = planOf(cwd, base, headRev, { manifest: true });
    if (plan.invalid) {
      console.error(plan.invalid);
      process.exit(2);
    }
    console.log("BASE=" + base);
    const lines = plan.lines.length ? plan.lines : ["TIER=T3", "REASON=" + plan.reason, "GATE=full"];
    const hasTrack = lines.some((line) => line.startsWith("TRACK="));
    const out = [];
    for (const line of lines) {
      out.push(line);
      if (line.startsWith("TRACK=")) {
        if (plan.impact) out.push("IMPACT=" + plan.impact);
      } else if (!hasTrack && line.startsWith("TOKENS=")) {
        out.push("TRACK=" + plan.track);
        if (plan.impact) out.push("IMPACT=" + plan.impact);
      }
    }
    if (!out.some((line) => line.startsWith("TRACK="))) {
      out.push("TRACK=" + plan.track);
      if (plan.impact) out.push("IMPACT=" + plan.impact);
    }
    for (const line of out) console.log(line);
    if (!SHORT.includes(plan.gate)) {
      const after = afterFor(plan.gate);
      const gateRows = GATES[plan.gate] || [];
      for (const step of plan.steps) {
        console.log("STEP=" + step);
        // A wait for a row NEEDS dropped is left out. One for a row the gate never had keeps its AFTER line, so
        // gate-runner.js still refuses a hand-written plan whose order names a row that is not there.
        const dropped = step in after && gateRows.includes(after[step]) && !plan.steps.includes(after[step]);
        if (step in after && !dropped) console.log("AFTER=" + after[step]);
      }
    }
  } else {
    console.error("usage: merge-gate.js --staged | --all | --plan [base] | --delta-plan <parent> [<head>] [--base <base>]");
    process.exit(2);
  }
}
