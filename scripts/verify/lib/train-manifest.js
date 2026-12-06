#!/usr/bin/env node
"use strict";
// The train's manifest: the lane merges on integ/train-<id>, the stamps that gate the combined tree, and the tip
// review. One function reads the repo and returns the object; the CLI modes below print the pieces train.sh needs,
// so the shell never parses JSON with anything but this file.
//   node lib/train-manifest.js --json
//   node lib/train-manifest.js --base                         the train base D only
//   node lib/train-manifest.js --status
//   node lib/train-manifest.js --card [attestation json]
//   node lib/train-manifest.js --recommendation [attestation json]   MERGE-READY or BLOCKED
//   node lib/train-manifest.js --issues
//   node lib/train-manifest.js --check-lane <head> <base>     exit 0 with the receipt path, else 3 with why
//   node lib/train-manifest.js --covered <tree> <base>        exit 0 printing the stamps that cover the gate, else 1 printing the gate plan
//   node lib/train-manifest.js --record-review <kind> <head>  record the tip review kind and scope for the head
//   node lib/train-manifest.js --close <merged>               exit 0 when the merged tree is the gated, reviewed train tree
//   node lib/train-manifest.js --stamps                       the stamp refs of this train, one per line
//   node lib/train-manifest.js --pr-number                    a gh JSON object on stdin -> the number, else 3
//   node lib/train-manifest.js --pr-merged                    a gh JSON object on stdin -> the merge sha, else 3
// It reads the repo from the working directory, never from its own path. With --stdin, --card,
// --recommendation, --issues and --stamps read a manifest that --json printed instead of reading the repo again.

const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

// Replace refs let local state show another ancestry, tree or stamp than the commit that lands; ignore them for every
// git read. Set on the process so gate-stamp.js, which spawns git with this env, inherits it too.
process.env.GIT_NO_REPLACE_OBJECTS = "1";

const gateStamp = require("./gate-stamp.js");
const { changedPaths } = require("./changed-paths.js");
const { approval, fullShaAncestor, repoMeta } = require("./train-receipt.js");
const { cardId: sharedCardId, encodeReceipt } = require("../../autopilot/lib/verdict-card");
const { COVERS } = require("../risk-tier.js");

const STAMP_KINDS = ["t0", "t1", "t2", "design", "full", "calendar", "harness"];
// These kinds name a range as well as a tree: the short gates judge a diff, and the harness gate names its base.
const BASED_KINDS = new Set(["t0", "t1", "t2", "harness"]);

// The base this train was cut at, recorded by `train.sh start` in the worktree's git dir: the merge base with
// origin/dev/build moved with origin while the lane receipts stayed on the base the lanes branched from (issue #173).
const BASE_FILE = "parentodo-train-base";
const REVIEW_FILE = "parentodo-train-review.json";

// A train touching one of these changes the gate, tiers, base, hooks or trust set, so its tip review is interrogate.
// The Macs' disks ignore case, so every name compares case-insensitively (issue #137).
const TRUST_PATH = [
  /^scripts\//i, /^\.githooks\//i, /^functions\/tools\//i, /^parentodo-ios\/scripts\//i,
  /^\.claude\//i, /^\.agents\//i, /(^|\/)(AGENTS|CLAUDE)\.md$/i, /^(README|GLOSSARY)\.md$/i,
  /^\.github\//i, /^docs\/(policies|adr|agents)\//i, /(^|\/)package(-lock)?\.json$/i,
  /(^|\/)(yarn\.lock|pnpm-lock\.yaml|npm-shrinkwrap\.json|Gemfile\.lock|Package\.resolved)$/i,
  /^parentodo-ios\/project\.yml$/i, /^Makefile$/i,
];
const isTrustPath = (rel) => TRUST_PATH.some((re) => re.test(rel));

function fail(message, exitCode = 2) {
  const error = new Error(message);
  error.exitCode = exitCode;
  throw error;
}

function run(cwd, command, args, options = {}) {
  return spawnSync(command, args, {
    cwd,
    input: options.input,
    encoding: options.encoding === undefined ? "utf8" : options.encoding,
    maxBuffer: 256 * 1024 * 1024,
  });
}

function git(cwd, args, options = {}) {
  const result = run(cwd, "git", args, options);
  if (result.status !== 0) {
    if (options.allowFail) return null;
    const why = String(result.stderr || result.stdout || "").trim();
    throw new Error("git " + args.join(" ") + " failed" + (why ? ": " + why : ""));
  }
  return options.encoding === null ? result.stdout : String(result.stdout).trim();
}

function resolveCommit(cwd, rev) {
  const result = run(cwd, "git", ["rev-parse", "--verify", "--quiet", rev + "^{commit}"]);
  if (result.status !== 0) fail("cannot resolve " + rev + " to a commit", 3);
  return result.stdout.trim();
}

function trainBranch(cwd) {
  const result = run(cwd, "git", ["symbolic-ref", "--quiet", "--short", "HEAD"]);
  if (result.status !== 0) fail("HEAD is detached, so this is not a train worktree. Fix: run the command in a worktree of integ/train-<id>.", 2);
  const branch = result.stdout.trim();
  if (!branch.startsWith("integ/train-")) {
    fail("this worktree is on " + branch + ", not a train branch. Fix: run the command in a worktree of integ/train-<id>.", 2);
  }
  return branch;
}

function baseRef(cwd) {
  for (const ref of ["refs/remotes/origin/dev/build", "refs/heads/dev/build"]) {
    if (run(cwd, "git", ["rev-parse", "--verify", "--quiet", ref]).status === 0) return ref;
  }
  fail("this clone has no dev/build branch to take the train's base from", 2);
}

// The lane a merge commit lands, from `Issue: #n` (`train.sh add`) or the older `lane: <name> (<sha>)` form (issue #179).
function laneMerge(cwd, commit) {
  if (parentShas(cwd, commit).length !== 2) return null;
  return laneId(git(cwd, ["log", "-1", "--format=%B", commit]));
}

function laneId(message) {
  const issue = message.match(/^Issue: #([0-9]+)$/m);
  if (issue) return { issue: Number(issue[1]), name: null };
  const lane = message.match(/^lane: (\S+) \(([0-9a-f]{7,40})\)$/m);
  if (lane) return { issue: null, name: lane[1] };
  return null;
}

function isLaneMerge(cwd, commit) {
  return laneMerge(cwd, commit) !== null;
}

function gitDir(cwd) {
  const meta = repoMeta(cwd);
  if (!meta) fail("cannot find the git dir", 2);
  return meta.gitDir;
}

function recordedBase(cwd) {
  try {
    const text = fs.readFileSync(path.join(gitDir(cwd), BASE_FILE), "utf8").trim();
    return /^[0-9a-f]{40}$/.test(text) ? text : null;
  } catch {
    return null;
  }
}

// D0 is the base recorded at `train.sh start`, so the manifest and every lane receipt judge one base (issue #173). A
// train started before this record falls back to the merge base, and once landed walks back over its lane merges.
function baseSha(cwd, branch, head) {
  const recorded = recordedBase(cwd);
  if (recorded) {
    if (!fullShaAncestor(cwd, recorded, head)) {
      fail("the recorded base " + recorded + " is not an ancestor of HEAD, so the base record is stale. Fix: rebuild the train from its base.", 2);
    }
    return recorded;
  }
  const result = run(cwd, "git", ["merge-base", branch, baseRef(cwd)]);
  if (result.status !== 0) fail("cannot find the merge base of " + branch + " and dev/build", 2);
  const mergeBase = result.stdout.trim();
  if (mergeBase !== head) return mergeBase;
  let commit = head;
  let base = mergeBase;
  while (isLaneMerge(cwd, commit)) {
    const parent = parentShas(cwd, commit)[0];
    base = parent;
    commit = parent;
  }
  return base;
}

// The gates the base's tier tool asks of the range, as merge-gate.js's TRACK_PLANS reads them: the product gate for
// track A, the harness gate for B, both for MIXED. The tool comes from the base commit, so a lane cannot lower its own
// gate. null, which no stamp covers, when the base has no tier tool, the tool gives no verdict, or it names a track
// merge-gate.js refuses.
function gatePlan(cwd, base, head) {
  const blob = run(cwd, "git", ["cat-file", "blob", base + ":scripts/verify/risk-tier.js"], { encoding: null });
  if (blob.status !== 0) return null;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-train-tier-"));
  try {
    const tool = path.join(dir, "risk-tier.js");
    fs.writeFileSync(tool, blob.stdout);
    const result = run(cwd, process.execPath, [tool, "--plan", base, head]);
    if (result.status !== 0 || !/^TIER=T[0-3]\nTOKENS=/.test(result.stdout)) return null;
    let gate = null;
    let track = null;
    for (const line of String(result.stdout).split("\n")) {
      if (line.startsWith("GATE=")) gate = line.slice("GATE=".length).trim();
      else if (line.startsWith("TRACK=")) track = line.slice("TRACK=".length).trim();
    }
    if (!gate || ![null, "A", "B", "MIXED"].includes(track)) return null;
    if (track === "B") return { track, required: ["harness"] };
    if (track === "MIXED") return { track, required: [gate, "harness"] };
    return { track: "A", required: [gate] };
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

// A stamp counts only when its own recorded range reaches the admission base, the same test merge-gate.covered()
// applies. A full, design or calendar record whose range starts above this train's base gated some other range.
function stampRefs(cwd, tree, base) {
  const candidates = STAMP_KINDS.map((kind) => "refs/gates/" + kind + "/" + tree + (BASED_KINDS.has(kind) ? "/" + base : ""));
  const objects = new Map();
  const listed = git(cwd, ["for-each-ref", "--format=%(objectname) %(refname)", ...candidates], { allowFail: true }) || "";
  for (const line of listed.split("\n").filter(Boolean)) {
    const at = line.indexOf(" ");
    objects.set(line.slice(at + 1), line.slice(0, at));
  }
  return candidates.filter((ref) => objects.has(ref) && gateStamp.state(cwd, ref, objects.get(ref)) === "stamp" && gateStamp.recordDeltaCovers(cwd, ref, base));
}

const kindOf = (ref) => ref.split("/")[2];

// A stamp covers a gate when the tier tool's COVERS says so. The harness gate is not in COVERS: it covers itself. A
// MIXED run of merge-gate.js runs the product rows with the harness rows under the harness stamp, so in a MIXED plan
// that stamp covers the product gate too. A plan is covered when every gate it requires is.
function stampCovers(ref, gate, track) {
  const kind = kindOf(ref);
  if (kind === "harness") return gate === "harness" || track === "MIXED";
  return (COVERS[kind] || []).includes(gate);
}

function covers(plan, stamps) {
  if (plan === null) return false;
  return plan.required.every((gate) => stamps.some((ref) => stampCovers(ref, gate, plan.track)));
}

function parentShas(cwd, commit) {
  const result = run(cwd, "git", ["rev-list", "--parents", "-n", "1", commit]);
  if (result.status !== 0) return [];
  return result.stdout.trim().split(/\s+/).slice(1);
}

function lanesOf(cwd, base, head) {
  const result = run(cwd, "git", ["log", "-z", "--first-parent", "--reverse", "--format=%H %P%n%B", base + ".." + head]);
  if (result.status !== 0) fail("cannot list the train commits", 2);
  const lanes = [];
  for (const entry of result.stdout.split("\0").filter(Boolean)) {
    const newline = entry.indexOf("\n");
    const [commit, ...parents] = entry.slice(0, newline).trim().split(/\s+/);
    const id = parents.length === 2 ? laneId(entry.slice(newline + 1).trim()) : null;
    if (!id) continue;
    const receipt = approval(cwd, parents[1], base);
    lanes.push({
      issue: id.issue,
      name: id.name,
      head: parents[1],
      merge: commit,
      receipt: receipt.ok ? { ...receipt.data, path: receipt.path } : null,
    });
  }
  return lanes;
}

function originTrainExists(cwd, branch) {
  return run(cwd, "git", ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + branch]).status === 0;
}

// A new top-level folder or lockfile is a trust path too: the policy names both, and pr-conditions treats them so.
function touchesTrustPaths(cwd, base, head) {
  const changed = changedPaths({ root: cwd, from: base, to: head });
  if (changed.some(isTrustPath)) return true;
  const top = new Set((git(cwd, ["ls-tree", "--name-only", base]) || "").split("\n").filter(Boolean));
  return changed.some((rel) => !top.has(rel.split("/")[0]));
}

function reviewRecordPath(cwd) {
  return path.join(gitDir(cwd), REVIEW_FILE);
}

function readReviewRecord(cwd) {
  try {
    const record = JSON.parse(fs.readFileSync(reviewRecordPath(cwd), "utf8"));
    if (!record || typeof record !== "object" || !/^[0-9a-f]{40}$/.test(record.head || "")) return null;
    return record;
  } catch {
    return null;
  }
}

// A trust-path train is reviewed by an interrogate panel; any other by one independent review. The kind is tied to the head.
function reviewSatisfied(requiredKind, recorded) {
  if (requiredKind !== "interrogate") return true;
  return Boolean(recorded && recorded.kind === "interrogate");
}

function buildManifest(cwd) {
  const branch = trainBranch(cwd);
  const id = branch.slice("integ/train-".length);
  const head = git(cwd, ["rev-parse", "HEAD"]);
  const base = baseSha(cwd, branch, head);
  const tree = git(cwd, ["rev-parse", "HEAD^{tree}"]);
  const lanes = lanesOf(cwd, base, head);
  const plan = gatePlan(cwd, base, head);
  const stamps = stampRefs(cwd, tree, base);
  const tip = approval(cwd, head, base);
  const receipt = tip.ok ? { ...tip.data, path: tip.path } : null;
  const requiredReview = { kind: touchesTrustPaths(cwd, base, head) ? "interrogate" : "independent", scope: "integration" };
  const recorded = readReviewRecord(cwd);
  const recordedReview = recorded && recorded.head === head ? { kind: recorded.kind, scope: recorded.scope } : null;

  let state = "collecting";
  if (lanes.length > 0 && covers(plan, stamps)) {
    state = "gated";
    if (receipt && receipt.verdict === "APPROVE" && tip.kind !== "self" && reviewSatisfied(requiredReview.kind, recordedReview)) {
      state = "reviewed";
      if (originTrainExists(cwd, branch)) state = "landed";
    }
  }
  // A card expires when origin/dev/build has advanced past D, because the branch point moved. A base cut from a
  // local dev/build ahead of origin is not stale while origin is still an ancestor of D; land then names the
  // push that makes the base reach origin.
  const originTip = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/dev/build"], { allowFail: true });
  const stale = originTip && !fullShaAncestor(cwd, originTip, base) ? originTip : false;

  return {
    id,
    branch,
    base: { sha: base },
    head: { sha: head, tree },
    state,
    lanes,
    gate: { track: plan ? plan.track : null, required: plan ? plan.required : null, stamps },
    receipt,
    review: { required: requiredReview, recorded: recordedReview },
    stale,
  };
}

function statusLine(manifest) {
  const gate = manifest.gate.required === null ? "unknown" : manifest.gate.required.join("+");
  const stamps = manifest.gate.stamps.length ? manifest.gate.stamps.join(",") : "none";
  const receipt = manifest.receipt ? manifest.receipt.kind || "independent" : "none";
  const reviewInfo = manifest.review || { required: { kind: "independent" }, recorded: null };
  const review = reviewInfo.required.kind + ":" + (reviewInfo.recorded ? reviewInfo.recorded.kind : "none");
  return [
    "train", manifest.branch,
    "state=" + manifest.state,
    "base=" + manifest.base.sha,
    "tip=" + manifest.head.sha,
    "lanes=" + manifest.lanes.length,
    "gate=" + gate + ":" + stamps,
    "receipt=" + receipt,
    "review=" + review,
  ].join(" ");
}

const planOf = (manifest) => (manifest.gate.required === null ? null : { track: manifest.gate.track, required: manifest.gate.required });

// The card names and hashes a stamp that covers the whole plan when one does, not merely the first kind in order.
function coveringStamp(manifest) {
  const stamps = manifest.gate.stamps || [];
  return stamps.find((ref) => covers(planOf(manifest), [ref])) || stamps[0] || "";
}

function cardId(manifest, pr) {
  return sharedCardId({
    pr,
    base: manifest.base.sha,
    head: manifest.head.sha,
    tree: manifest.head.tree,
    gate: coveringStamp(manifest),
    receipt: manifest.receipt ? manifest.receipt.path || "" : "",
  });
}

const ANGLES = ["correctness/domain", "security/data", "tests/evidence", "ui/ux/a11y", "design/docs"];

// A moved base expires the card (criterion 11): no attestation can make a stale card ready.
function readiness(manifest, attestation) {
  const angles = attestation && attestation.angles ? attestation.angles : {};
  const test = attestation && attestation.independentTest;
  const live = attestation && typeof attestation.liveProof === "string" && attestation.liveProof.trim();
  return ["reviewed", "landed"].includes(manifest.state) && !manifest.stale && Boolean(attestation) && ANGLES.every((key) => typeof angles[key] === "string" && angles[key].trim()) && Boolean(test) && Boolean(live);
}

// The issue #146 criterion 10 card. The five angle lanes, the live proof and the independent test come from the
// autopilot lane as an attestation; the train alone cannot supply them, and an unattested card blocks.
function card(manifest, attestation = null, pr = "") {
  const angles = attestation && attestation.angles ? attestation.angles : {};
  const test = attestation && attestation.independentTest;
  const live = attestation && typeof attestation.liveProof === "string" && attestation.liveProof.trim();
  const verdict = readiness(manifest, attestation) ? "MERGE-READY" : "BLOCKED";
  const stamp = coveringStamp(manifest);
  const gate = (stamp.match(/^refs\/gates\/([^/]+)\//) || [])[1] || (manifest.gate.required === null ? "unknown" : manifest.gate.required.join("+"));
  const text = (value, absent) => (value ? value : "UNKNOWN (" + absent + ")");
  const receipt = manifest.receipt || {};
  const review = manifest.review || { required: { kind: "independent" }, recorded: null };
  return [
    "Autopilot verdict",
    "Recommendation: " + verdict,
    "Card-Id: " + cardId(manifest, pr),
    "Train: " + manifest.branch,
    "Base D: " + manifest.base.sha,
    "Head H: " + manifest.head.sha,
    "Merge tree T2: " + manifest.head.tree,
    "Card time: " + new Date().toISOString(),
    "Gate: " + gate + " " + (covers(planOf(manifest), manifest.gate.stamps || []) ? "pass" : "fail") + " stamp=" + (stamp || "none"),
    "Skip: " + (attestation && attestation.skip ? attestation.skip : "none recorded by the train"),
    "Independent test: " + (test ? "session=" + test.session + " cmd=" + test.cmd + " output=" + test.output : "UNKNOWN (no attestation)"),
    "Independent review: reviewer=" + (receipt.reviewer || "none") + " receipt=" + (receipt.path ? encodeReceipt(receipt.path) : "none") + " range=" + manifest.base.sha + ".." + manifest.head.sha + " verdict=" + (receipt.verdict || "none"),
    "Review kind: " + (review.recorded ? review.recorded.kind : "none") + " scope=" + (review.recorded ? review.recorded.scope : "none") + " required=" + review.required.kind,
    "Hold: none",
    "Live proof: " + (live ? attestation.liveProof : "UNKNOWN (no attestation)"),
    "Angles:",
    ...ANGLES.map((key) => "- " + key + ": " + text(angles[key], "no attestation")),
    "Follow-ups: " + (attestation && attestation.followUps ? attestation.followUps : "none"),
    "Open owner questions: " + (attestation && attestation.openOwnerQuestions ? attestation.openOwnerQuestions : "none"),
    ...manifest.lanes.map((lane) => "Lane: " + (lane.issue != null ? "#" + lane.issue : lane.name) + " head " + lane.head + " merge " + lane.merge + " receipt " + (lane.receipt ? (lane.receipt.kind || "independent") + " " + lane.receipt.verdict : "none")),
    "Stale: " + (manifest.stale ? "base moved to " + manifest.stale : "no"),
    "Merged by: owner or the PR's designer. The lead never merges.",
  ].join("\n");
}

function stdinJson() {
  try {
    return JSON.parse(fs.readFileSync(0, "utf8"));
  } catch {
    return null;
  }
}

function attestationAt(file) {
  if (!file) return null;
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (error) {
    fail("cannot read the attestation at " + file + ": " + error.message, 2);
  }
}

function main() {
  const cwd = process.cwd();
  const [mode, ...args] = process.argv.slice(2);
  const fromStdin = args.includes("--stdin");
  const rest = args.filter((arg) => arg !== "--stdin");
  const manifestOf = () => {
    if (!fromStdin) return buildManifest(cwd);
    const manifest = stdinJson();
    if (!manifest || !manifest.base || !manifest.head || !manifest.gate || !Array.isArray(manifest.lanes)) fail("stdin holds no train manifest", 2);
    return manifest;
  };
  try {
    switch (mode) {
      case "--pr-number": {
        const data = stdinJson();
        if (data && Number.isInteger(data.number)) {
          process.stdout.write(String(data.number));
          return 0;
        }
        fail("the gh output holds no pull request number", 3);
      }
      case "--pr-merged": {
        const data = stdinJson();
        if (data && data.state === "MERGED" && data.mergeCommit && typeof data.mergeCommit.oid === "string") {
          process.stdout.write(data.mergeCommit.oid);
          return 0;
        }
        fail("the pull request is " + (data && data.state ? data.state : "not merged") + ", so no merge commit to check", 3);
      }
      case "--check-lane": {
        const [head, base] = rest;
        if (!head || !base) fail("usage: --check-lane <head> <base>", 2);
        const sha = resolveCommit(cwd, head);
        const receipt = approval(cwd, sha, base);
        if (!receipt.ok) fail(receipt.reason + " (lane base " + base + ")", 3);
        process.stdout.write(receipt.path);
        return 0;
      }
      case "--stamps": {
        const manifest = manifestOf();
        process.stdout.write(manifest.gate.stamps.join("\n"));
        return 0;
      }
      case "--covered": {
        const [tree, base] = rest;
        if (!tree || !base) fail("usage: --covered <tree> <base>", 2);
        const head = git(cwd, ["rev-parse", "HEAD"]);
        const stamps = stampRefs(cwd, tree, base);
        const plan = gatePlan(cwd, base, head);
        if (!covers(plan, stamps)) {
          process.stdout.write(plan ? plan.required.join("+") + " (track " + plan.track + ")" : "none (the base tier tool gives no plan, so no stamp gates this train)");
          return 1;
        }
        process.stdout.write(stamps.join("\n"));
        return 0;
      }
      case "--issues": {
        const manifest = manifestOf();
        process.stdout.write(manifest.lanes.filter((lane) => lane.issue != null).map((lane) => lane.issue).join("\n"));
        return 0;
      }
      case "--record-review": {
        const [kind, headArg] = rest;
        if (!["interrogate", "independent"].includes(kind)) fail("the review kind is interrogate or independent, not " + (kind || "(none)"), 2);
        const reviewHead = resolveCommit(cwd, headArg || "HEAD");
        const record = { head: reviewHead, kind, scope: "integration", recordedAt: new Date().toISOString() };
        fs.writeFileSync(reviewRecordPath(cwd), JSON.stringify(record) + "\n");
        process.stdout.write(JSON.stringify(record));
        return 0;
      }
      case "--close": {
        const [mergedArg] = rest;
        if (!mergedArg) fail("usage: --close <merged>", 2);
        const merged = resolveCommit(cwd, mergedArg);
        const branch = trainBranch(cwd);
        const branchTip = git(cwd, ["rev-parse", "refs/heads/" + branch]);
        const base = baseSha(cwd, branch, branchTip);
        const parents = parentShas(cwd, merged);
        const trainTip = parents.length === 2 ? parents[1] : merged;
        if (trainTip !== branchTip) {
          fail("the merged commit " + merged + " lands " + trainTip + ", not this train's tip " + branchTip + ", so the merged tree is not this train's tree", 1);
        }
        const t2 = git(cwd, ["rev-parse", trainTip + "^{tree}"]);
        const mergedTree = git(cwd, ["rev-parse", merged + "^{tree}"]);
        if (mergedTree !== t2) {
          fail("the merged commit " + merged + " has tree " + mergedTree + ", not the train tree T2 " + t2 + ", so the merge changed the tree", 1);
        }
        const stamps = stampRefs(cwd, t2, base);
        if (!covers(gatePlan(cwd, base, trainTip), stamps)) {
          fail("no gate stamp covers the merged tree " + t2 + " for base " + base + ", so an ungated tree landed", 1);
        }
        const receipt = approval(cwd, trainTip, base);
        if (!receipt.ok) fail("the merged train tip " + trainTip + " is not reviewed: " + receipt.reason, 1);
        if (receipt.kind === "self") fail("the merged train tip " + trainTip + " carries only a self receipt, and the train tip needs an independent review", 1);
        const requiredKind = touchesTrustPaths(cwd, base, trainTip) ? "interrogate" : "independent";
        const recorded = readReviewRecord(cwd);
        const recordedReview = recorded && recorded.head === trainTip ? { kind: recorded.kind, scope: recorded.scope } : null;
        if (!reviewSatisfied(requiredKind, recordedReview)) {
          fail("this train touches the trust paths, so its tip needs an interrogate review, but its review kind is " + ((recordedReview && recordedReview.kind) || "none"), 1);
        }
        process.stdout.write(merged + "\n");
        return 0;
      }
      case "--base": {
        const branch = trainBranch(cwd);
        process.stdout.write(baseSha(cwd, branch, git(cwd, ["rev-parse", "HEAD"])));
        return 0;
      }
      case "--json": {
        process.stdout.write(JSON.stringify(buildManifest(cwd)));
        return 0;
      }
      case "--status": {
        process.stdout.write(statusLine(buildManifest(cwd)));
        return 0;
      }
      case "--card": {
        let attestation = null;
        let pr = "";
        for (let i = 0; i < rest.length; i += 1) {
          if (rest[i] === "--pr") { pr = rest[i + 1] || ""; i += 1; }
          else if (attestation === null) attestation = rest[i];
        }
        process.stdout.write(card(manifestOf(), attestationAt(attestation), pr));
        return 0;
      }
      case "--recommendation": {
        const manifest = manifestOf();
        process.stdout.write(readiness(manifest, attestationAt(rest[0])) ? "MERGE-READY" : "BLOCKED");
        return 0;
      }
      default:
        fail("usage: train-manifest.js --json | --base | --status | --card [attestation] | --recommendation [attestation] | --issues | --stamps | --check-lane <head> <base> | --covered <tree> <base> | --record-review <kind> <head> | --close <merged> | --pr-number | --pr-merged", 2);
    }
    return 0;
  } catch (error) {
    if (error && error.exitCode) {
      process.stderr.write("train-manifest: " + error.message + "\n");
      return error.exitCode;
    }
    process.stderr.write("train-manifest: " + (error && error.message ? error.message : String(error)) + "\n");
    return 1;
  }
}

module.exports = { buildManifest, statusLine, card, approval, stampRefs, covers, gatePlan, kindOf, isTrustPath };

if (require.main === module) process.exit(main());
