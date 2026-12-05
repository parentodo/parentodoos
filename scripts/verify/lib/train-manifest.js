#!/usr/bin/env node
"use strict";
// The train's manifest: the lane merges on integ/train-<id>, the stamps that gate the combined tree, and the tip
// review. One function reads the repo and returns the object; the CLI modes below print the pieces train.sh needs,
// so the shell never parses JSON with anything but this file.
//   node lib/train-manifest.js --json
//   node lib/train-manifest.js --status
//   node lib/train-manifest.js --card [attestation json]
//   node lib/train-manifest.js --recommendation [attestation json]   MERGE-READY or BLOCKED
//   node lib/train-manifest.js --issues
//   node lib/train-manifest.js --check-lane <head> <base>     exit 0 with the receipt path, else 3 with why
//   node lib/train-manifest.js --covered <tree> <base>        exit 0 printing the stamps that cover the gate, else 1
//   node lib/train-manifest.js --record-review <kind> <head>  record the tip review kind and scope for the head
//   node lib/train-manifest.js --close <merged>               exit 0 when the merged tree is the gated, reviewed train tree
//   node lib/train-manifest.js --stamps                       the stamp refs of this train, one per line
//   node lib/train-manifest.js --pr-number                    a gh JSON object on stdin -> the number, else 3
//   node lib/train-manifest.js --pr-merged                    a gh JSON object on stdin -> the merge sha, else 3
// It reads the repo from the working directory, never from its own path.

const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

// Replace refs let local state show another ancestry, tree or stamp than the commit that lands; ignore them for every
// git read. Set on the process so gate-stamp.js, which spawns git with this env, inherits it too.
process.env.GIT_NO_REPLACE_OBJECTS = "1";

const gateStamp = require("./gate-stamp.js");
const { changedPaths } = require("./changed-paths.js");
const { cardId: sharedCardId } = require("../../autopilot/lib/verdict-card");
const { COVERS } = require("../risk-tier.js");

const STAMP_KINDS = ["t0", "t1", "t2", "design", "full", "calendar", "harness"];
// These kinds name a range as well as a tree: the short gates judge a diff, and the harness gate names its base.
const BASED_KINDS = new Set(["t0", "t1", "t2", "harness"]);

// The base this train was cut at, recorded by `train.sh start` in the worktree's git dir: the merge base with
// origin/dev/build moved with origin while the lane receipts stayed on the base the lanes branched from (issue #173).
const BASE_FILE = "parentodo-train-base";
const REVIEW_FILE = "parentodo-train-review.json";

// The reviewer shapes review-receipt.sh record accepts (scripts/review/lib/report-rules.sh).
const AGENT_ID = /^agent:[a-z0-9][a-z0-9._-]*:[A-Za-z0-9][A-Za-z0-9._-]{5,}$/;
const HUMAN_ID = /^human:[A-Za-z0-9][A-Za-z0-9._-]*$/;
const validIdentity = (id) => typeof id === "string" && (AGENT_ID.test(id) || HUMAN_ID.test(id));

// A train touching one of these changes the gate, tiers, base, hooks or trust set, so its tip review is interrogate.
const TRUST_PATH = [
  /^scripts\//, /^\.githooks\//, /^functions\/tools\//, /^parentodo-ios\/scripts\//,
  /^\.claude\//, /^\.agents\//, /(^|\/)(AGENTS|CLAUDE)\.md$/, /^(README|GLOSSARY)\.md$/,
  /^\.github\//, /^docs\/(policies|adr|agents)\//, /(^|\/)package(-lock)?\.json$/,
  /^parentodo-ios\/project\.yml$/, /^Makefile$/,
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
  const message = git(cwd, ["log", "-1", "--format=%B", commit]);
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
  const result = run(cwd, "git", ["rev-parse", "--path-format=absolute", "--git-dir"]);
  if (result.status !== 0) fail("cannot find the git dir", 2);
  const out = result.stdout.trim();
  return path.isAbsolute(out) ? out : path.resolve(cwd, out);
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
function baseSha(cwd, branch) {
  const recorded = recordedBase(cwd);
  if (recorded) return recorded;
  const result = run(cwd, "git", ["merge-base", branch, baseRef(cwd)]);
  if (result.status !== 0) fail("cannot find the merge base of " + branch + " and dev/build", 2);
  const mergeBase = result.stdout.trim();
  const head = git(cwd, ["rev-parse", "HEAD"]);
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

function commonDir(cwd) {
  const result = run(cwd, "git", ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
  if (result.status !== 0) throw new Error("cannot find the git common dir");
  const out = result.stdout.trim();
  return path.isAbsolute(out) ? out : path.resolve(cwd, out);
}

function receiptsDir(cwd) {
  return process.env.PARENTODO_REVIEW_RECEIPTS_DIR || path.join(commonDir(cwd), "parentodo-review-receipts");
}

function readReceipt(file) {
  let text;
  try {
    text = fs.readFileSync(file, "utf8");
  } catch {
    return null;
  }
  try {
    return JSON.parse(text);
  } catch {
    fail("malformed receipt JSON at " + file, 3);
  }
}

function fullShaAncestor(cwd, ancestor, commit) {
  if (!/^[0-9a-f]{40}$/.test(ancestor || "") || !/^[0-9a-f]{40}$/.test(commit || "")) return false;
  return run(cwd, "git", ["merge-base", "--is-ancestor", ancestor, commit]).status === 0;
}

// A self receipt covers only what review-receipt.sh's self_eligible accepts: docs or tests, no policy path, no removed test.
function selfEligible(cwd, from, to) {
  const lib = path.resolve(__dirname, "../../review/lib/self-eligible.sh");
  const splitCheck = path.resolve(__dirname, "../check-split-equivalence.js");
  if (!fs.existsSync(lib)) return { ok: false, reason: "independent receipt is required: " + lib + " is missing" };
  const script = 'source "$SELF_ELIGIBLE"; SPLIT_CHECK="$SELF_SPLIT"; if self_eligible "$1" "$2"; then exit 0; else printf "%s" "$SELF_REASON" >&2; exit 1; fi';
  const result = spawnSync("bash", ["-c", script, "self-eligible", from, to], {
    cwd,
    env: { ...process.env, GIT_NO_REPLACE_OBJECTS: "1", SELF_ELIGIBLE: lib, SELF_SPLIT: splitCheck },
    encoding: "utf8",
  });
  if (result.status === 0) return { ok: true };
  const why = String(result.stderr || result.stdout || "").trim();
  return { ok: false, reason: why || "not self-eligible" };
}

// The APPROVE receipt at sha, judged as review-receipt.sh verify does: it names this head and a reviewer, and a self
// receipt covers only a docs-or-tests range (issue #167). An independent receipt is read first, so an independent
// REQUEST_CHANGES is not bypassed by a self APPROVE; its range must start at or below the train base.
function receiptProblem(cwd, receipt, file, sha, base, kind) {
  if (receipt.verdict !== "APPROVE") return "the " + kind + " receipt at " + file + " is " + (receipt.verdict || "not APPROVE");
  if (!/^[0-9a-f]{40}$/.test(receipt.headSha || "")) {
    return "the " + kind + " receipt at " + file + " has no full headSha";
  }
  if (receipt.headSha !== sha) return "the " + kind + " receipt at " + file + " names head " + receipt.headSha + ", not " + sha;
  if (typeof receipt.reviewer !== "string" || !receipt.reviewer.trim()) {
    return "the " + kind + " receipt at " + file + " names no reviewer";
  }
  if (kind === "independent" && !validIdentity(receipt.reviewer)) {
    return "the independent receipt at " + file + " names reviewer " + receipt.reviewer + ", not agent:<runtime>:<id> or human:<name>";
  }
  if (!fullShaAncestor(cwd, receipt.baseSha, sha) || !fullShaAncestor(cwd, receipt.baseSha, base)) {
    return "the " + kind + " receipt base " + (receipt.baseSha || "(none)") + " does not reach from " + base + " to " + sha;
  }
  if (kind === "self") {
    const eligible = selfEligible(cwd, receipt.baseSha, sha);
    if (!eligible.ok) return "BLOCKED: independent review: " + eligible.reason;
  }
  return null;
}

function approval(cwd, sha, base) {
  const independentFile = path.join(receiptsDir(cwd), sha + ".json");
  const independent = readReceipt(independentFile);
  if (independent && typeof independent === "object") {
    const kind = independent.kind === "self" ? "self" : "independent";
    const problem = receiptProblem(cwd, independent, independentFile, sha, base, kind);
    if (problem) return { ok: false, reason: problem };
    return { ok: true, path: independentFile, kind, data: independent };
  }
  const selfFile = path.join(receiptsDir(cwd), sha + ".self.json");
  const selfReceipt = readReceipt(selfFile);
  if (selfReceipt && typeof selfReceipt === "object") {
    const problem = receiptProblem(cwd, selfReceipt, selfFile, sha, base, "self");
    if (problem) return { ok: false, reason: problem };
    return { ok: true, path: selfFile, kind: "self", data: selfReceipt };
  }
  return { ok: false, reason: "no receipt at " + sha + " (" + independentFile + " or " + selfFile + ")" };
}

// The gate kind the base's tier tool asks of the range. The tool comes from the base commit, so a lane cannot lower
// its own gate. A harness (or mixed) range asks for the harness gate. null when the base has no tier tool.
function requiredGate(cwd, base, head) {
  const blob = run(cwd, "git", ["cat-file", "blob", base + ":scripts/verify/risk-tier.js"], { encoding: null });
  if (blob.status !== 0) return null;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-train-tier-"));
  try {
    const tool = path.join(dir, "risk-tier.js");
    fs.writeFileSync(tool, blob.stdout);
    const result = run(cwd, process.execPath, [tool, "--plan", base, head]);
    if (result.status !== 0) return null;
    let gate = null;
    let track = null;
    for (const line of String(result.stdout).split("\n")) {
      if (line.startsWith("GATE=")) gate = line.slice("GATE=".length).trim();
      else if (line.startsWith("TRACK=")) track = line.slice("TRACK=".length).trim();
    }
    if (!gate) return null;
    return track === "B" || track === "MIXED" ? "harness" : gate;
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function stampRefs(cwd, tree, base) {
  const refs = [];
  for (const kind of STAMP_KINDS) {
    const ref = "refs/gates/" + kind + "/" + tree + (BASED_KINDS.has(kind) ? "/" + base : "");
    if (gateStamp.state(cwd, ref) === "stamp") refs.push(ref);
  }
  return refs;
}

const kindOf = (ref) => ref.split("/")[2];

// A stamp covers a gate when the tier tool's COVERS says so. The harness gate is not in COVERS: it covers itself.
function covers(required, stamps) {
  if (required === null) return stamps.length > 0;
  return stamps.some((ref) => {
    const kind = kindOf(ref);
    return (kind === "harness" ? ["harness"] : (COVERS[kind] || [])).includes(required);
  });
}

function parentShas(cwd, commit) {
  const result = run(cwd, "git", ["rev-list", "--parents", "-n", "1", commit]);
  if (result.status !== 0) return [];
  return result.stdout.trim().split(/\s+/).slice(1);
}

function lanesOf(cwd, base, head) {
  const result = run(cwd, "git", ["rev-list", "--first-parent", "--reverse", base + ".." + head]);
  if (result.status !== 0) fail("cannot list the train commits", 2);
  const lanes = [];
  for (const commit of result.stdout.split("\n").filter(Boolean)) {
    const id = laneMerge(cwd, commit);
    if (!id) continue;
    const receipt = approval(cwd, parentShas(cwd, commit)[1], base);
    lanes.push({
      issue: id.issue,
      name: id.name,
      head: parentShas(cwd, commit)[1],
      merge: commit,
      receipt: receipt.ok ? { ...receipt.data, path: receipt.path } : null,
    });
  }
  return lanes;
}

function originTrainExists(cwd, branch) {
  return run(cwd, "git", ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + branch]).status === 0;
}

function touchesTrustPaths(cwd, base, head) {
  return changedPaths({ root: cwd, from: base, to: head }).some(isTrustPath);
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
  const base = baseSha(cwd, branch);
  const head = git(cwd, ["rev-parse", "HEAD"]);
  const tree = git(cwd, ["rev-parse", "HEAD^{tree}"]);
  const lanes = lanesOf(cwd, base, head);
  const required = requiredGate(cwd, base, head);
  const stamps = stampRefs(cwd, tree, base);
  const tip = approval(cwd, head, base);
  const receipt = tip.ok ? { ...tip.data, path: tip.path } : null;
  const requiredReview = { kind: touchesTrustPaths(cwd, base, head) ? "interrogate" : "independent", scope: "integration" };
  const recorded = readReviewRecord(cwd);
  const recordedReview = recorded && recorded.head === head ? { kind: recorded.kind, scope: recorded.scope } : null;

  let state = "collecting";
  if (lanes.length > 0 && covers(required, stamps)) {
    state = "gated";
    if (receipt && receipt.verdict === "APPROVE" && reviewSatisfied(requiredReview.kind, recordedReview)) {
      state = "reviewed";
      if (originTrainExists(cwd, branch)) state = "landed";
    }
  }
  // A moved origin dev/build expires every card that has not landed: D is the branch point, and the criterion is
  // that D is still the remote tip.
  const originTip = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/dev/build"], { allowFail: true });
  const stale = originTip && originTip !== base ? originTip : false;

  return {
    id,
    branch,
    base: { sha: base },
    head: { sha: head, tree },
    state,
    lanes,
    gate: { required, stamps },
    receipt,
    review: { required: requiredReview, recorded: recordedReview },
    stale,
  };
}

function statusLine(manifest) {
  const gate = manifest.gate.required === null ? "unknown" : manifest.gate.required;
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

function cardId(manifest, pr) {
  return sharedCardId({
    pr,
    base: manifest.base.sha,
    head: manifest.head.sha,
    tree: manifest.head.tree,
    gate: manifest.gate.stamps[0] || "",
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
  const stamp = manifest.gate.stamps[0] || "";
  const gate = (stamp.match(/^refs\/gates\/([^/]+)\//) || [])[1] || (manifest.gate.required === null ? "unknown" : manifest.gate.required);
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
    "Gate: " + gate + " " + (stamp ? "pass" : "fail") + " stamp=" + (stamp || "none"),
    "Skip: " + (attestation && attestation.skip ? attestation.skip : "none recorded by the train"),
    "Independent test: " + (test ? "session=" + test.session + " cmd=" + test.cmd + " output=" + test.output : "UNKNOWN (no attestation)"),
    "Independent review: reviewer=" + (receipt.reviewer || "none") + " receipt=" + (receipt.path || "none") + " range=" + manifest.base.sha + ".." + manifest.head.sha + " verdict=" + (receipt.verdict || "none"),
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
  const [mode, ...rest] = process.argv.slice(2);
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
        const manifest = buildManifest(cwd);
        process.stdout.write(manifest.gate.stamps.join("\n"));
        return 0;
      }
      case "--covered": {
        const [tree, base] = rest;
        if (!tree || !base) fail("usage: --covered <tree> <base>", 2);
        const head = git(cwd, ["rev-parse", "HEAD"]);
        const stamps = stampRefs(cwd, tree, base);
        if (!covers(requiredGate(cwd, base, head), stamps)) return 1;
        process.stdout.write(stamps.join("\n"));
        return 0;
      }
      case "--issues": {
        const manifest = buildManifest(cwd);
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
        const base = baseSha(cwd, trainBranch(cwd));
        const parents = parentShas(cwd, merged);
        const trainTip = parents.length === 2 ? parents[1] : merged;
        const t2 = git(cwd, ["rev-parse", trainTip + "^{tree}"]);
        const mergedTree = git(cwd, ["rev-parse", merged + "^{tree}"]);
        if (mergedTree !== t2) {
          fail("the merged commit " + merged + " has tree " + mergedTree + ", not the train tree T2 " + t2 + ", so the merge changed the tree", 1);
        }
        const stamps = stampRefs(cwd, t2, base);
        if (!covers(requiredGate(cwd, base, trainTip), stamps)) {
          fail("no gate stamp covers the merged tree " + t2 + " for base " + base + ", so an ungated tree landed", 1);
        }
        const receipt = approval(cwd, trainTip, base);
        if (!receipt.ok) fail("the merged train tip " + trainTip + " is not reviewed: " + receipt.reason, 1);
        process.stdout.write(merged + "\n");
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
        process.stdout.write(card(buildManifest(cwd), attestationAt(attestation), pr));
        return 0;
      }
      case "--recommendation": {
        const manifest = buildManifest(cwd);
        process.stdout.write(readiness(manifest, attestationAt(rest[0])) ? "MERGE-READY" : "BLOCKED");
        return 0;
      }
      default:
        fail("usage: train-manifest.js --json | --status | --card [attestation] | --recommendation [attestation] | --issues | --stamps | --check-lane <head> <base> | --covered <tree> <base> | --record-review <kind> <head> | --close <merged> | --pr-number | --pr-merged", 2);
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

module.exports = { buildManifest, statusLine, card, approval, stampRefs, covers, requiredGate, kindOf };

if (require.main === module) process.exit(main());
