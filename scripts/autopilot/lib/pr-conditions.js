"use strict";

const SHA = /^[0-9a-f]{40}$/i;

// The Macs' disks ignore case, so docs/agents.md is docs/AGENTS.md there (issue #137).
const TRUST = [
  /^scripts\//i,
  /^parentodo-ios\/scripts\//i,
  /^functions\/tools\//i,
  /^\.claude\//i,
  /^\.agents\//i,
  /(^|\/)(AGENTS|CLAUDE)\.md$/i,
  /^README\.md$/i,
  /^GLOSSARY\.md$/i,
  /^\.github\//i,
  /^docs\/(policies|adr|agents)\//i,
  /(^|\/)package\.json$/i,
  /(^|\/)package-lock\.json$/i,
  /(^|\/)npm-shrinkwrap\.json$/i,
  /(^|\/)yarn\.lock$/i,
  /(^|\/)pnpm-lock\.yaml$/i,
  /^parentodo-ios\/project\.yml$/i,
  /^Makefile$/i,
];

const COVERS = {
  calendar: ["calendar", "full", "design", "t2", "t1", "t0"],
  full: ["full", "design", "t2", "t1", "t0"],
  design: ["design"],
  t2: ["t2", "t1", "t0"],
  t1: ["t1", "t0"],
  t0: ["t0"],
  // A harness stamp covers only a harness gate (scripts/verify/merge-gate.js ACCEPTS).
  harness: ["harness"],
};

const ANGLE_LANES = [
  "correctness/domain",
  "security/data",
  "tests/evidence",
  "ui/ux/a11y",
  "design/docs",
];

const LIVE_PROOF_PATHS = [
  /^parentodo-ios\/Parentodo\/Sources\//,
  /^parentodo-web\//,
  /\.xcstrings$/,
  /Assets\.xcassets\//,
];

const pass = (reason) => ({ status: "PASS", reason });
const block = (reason) => ({ status: "BLOCK", reason });
const unknown = (reason) => ({ status: "UNKNOWN", reason });
const ownerGate = (reason) => ({ status: "OWNER-GATE", reason });
const stale = (reason) => ({ status: "STALE", reason });
const pending = (reason) => ({ status: "PENDING", reason });

function changedPaths(facts) {
  return (facts.range?.paths || []).map((entry) => entry.path);
}

function trustHits(facts) {
  const paths = changedPaths(facts).filter((file) => TRUST.some((pattern) => pattern.test(file)));
  const tops = facts.range?.newTopLevel || [];
  const targets = facts.range?.newTargets || [];
  return [...new Set([...paths, ...tops, ...targets])];
}

function needsLiveProof(facts) {
  if (facts.liveProof?.needed === true) return true;
  return changedPaths(facts).some((file) => LIVE_PROOF_PATHS.some((pattern) => pattern.test(file)));
}

function unknownAngleKeys(angles) {
  return Object.keys(angles || {}).filter((key) => !ANGLE_LANES.includes(key));
}

const CONDITIONS = [
  {
    id: 1,
    key: "scope",
    label: "Pull request scope",
    phase: "pre-merge",
    evaluate(facts) {
      const pr = facts.pr;
      if (!pr) return unknown("pr facts missing");
      if (pr.state !== "OPEN") return block(`state ${pr.state ?? "missing"}, not OPEN`);
      if (pr.isDraft) return block("pull request is a draft");
      if (pr.isCrossRepository) return block("pull request is from a fork");
      if (pr.baseRefName !== "dev/build") return block(`base is ${pr.baseRefName ?? "missing"}, not dev/build`);
      if (!SHA.test(pr.headRefOid || "")) return block(`head ${pr.headRefOid ?? "missing"} is not a 40-hex sha`);
      if (facts.actor) {
        const allowed = facts.actor === "maceopark" || (pr.author === "enjay99" && facts.actor === "enjay99");
        if (!allowed) return block(`actor ${facts.actor} may not merge a PR by ${pr.author}`);
      }
      if (pr.blockers === undefined) return unknown("blocker facts unavailable; preflight checks them");
      if (!Array.isArray(pr.blockers)) return block("blocker facts are not a list");
      if (pr.blockers.length) return block(`open blockers: ${pr.blockers.join(", ")}`);
      return pass(facts.actor
        ? `open, not draft, dev/build base, actor ${facts.actor}`
        : "open, not draft, dev/build base; actor checked at preflight (criterion 13)");
    },
  },
  {
    id: 2,
    key: "trust-boundary",
    label: "Trust boundary",
    phase: "pre-merge",
    evaluate(facts) {
      const hits = trustHits(facts);
      if (hits.length) return ownerGate(`owner-only paths: ${hits.join(", ")}`);
      return pass("no trust path, new target, or new top-level path");
    },
  },
  {
    id: 3,
    key: "pinning",
    label: "Head pinning",
    phase: "pre-merge",
    evaluate(facts) {
      const range = facts.range;
      if (!range?.base || !range?.head || !range?.headRef || !facts.pr?.number) {
        return unknown("base, head, head reference, or PR number missing");
      }
      if (!SHA.test(range.base) || !SHA.test(range.head)) return unknown("base or head is not a 40-hex sha");
      const expected = `refs/pull/${facts.pr.number}/head`;
      if (range.headRef !== expected) return block(`head pinned from a branch, not the PR ref (${range.headRef})`);
      if (facts.pr.headRefOid && range.head !== facts.pr.headRefOid) {
        return block(`head moved to ${facts.pr.headRefOid}; run the verdict again for the new head`);
      }
      return pass(`${range.head} is ${expected}`);
    },
  },
  {
    id: 4,
    key: "clean-merge",
    label: "Clean merge",
    phase: "pre-merge",
    evaluate(facts) {
      const merge = facts.merge;
      if (!merge) return unknown("merge facts missing");
      if (merge.failed) return unknown(`merge tree could not be computed: ${merge.failed}`);
      if (merge.conflict) return block("merge would conflict");
      if (!SHA.test(merge.tree || "")) return unknown("merge tree missing or not a 40-hex sha");
      return pass(`merge tree ${merge.tree} with no conflict`);
    },
  },
  {
    id: 5,
    key: "gate",
    label: "Gate coverage",
    phase: "pre-merge",
    evaluate(facts) {
      const gate = facts.gate;
      if (!gate || !gate.kind || !gate.required || typeof gate.pass !== "boolean") return unknown("gate facts missing");
      if (!gate.pass) return block("gate did not pass");
      if (!gate.stamp) return block("gate stamp missing");
      if ((gate.skips || []).length) return block(`gate skipped: ${gate.skips.join(", ")}`);
      if ((gate.softFail || []).length) return block(`gate soft failures: ${gate.softFail.join(", ")}`);
      if (!COVERS[gate.kind]) return block(`unknown gate kind ${gate.kind}`);
      if (!COVERS[gate.kind].includes(gate.required)) return block(`gate ${gate.kind} does not cover ${gate.required}`);
      const tree = facts.merge?.tree;
      if (!tree) return unknown("the gate stamp cannot be bound because the merge tree is unknown");
      const parts = String(gate.stamp).split("/");
      if (parts[2] !== gate.kind || parts[3] !== tree) return block(`gate stamp ${gate.stamp} does not name ${gate.kind} at ${tree}`);
      return pass(`${gate.kind} covers ${gate.required} at ${gate.stamp}`);
    },
  },
  {
    id: 6,
    key: "independent-test",
    label: "Independent test",
    phase: "pre-merge",
    evaluate(facts) {
      const run = facts.test;
      if (!run) return unknown("test facts missing");
      if (!run.session || !run.author) return unknown("test session or author missing");
      if (run.session === run.author) return block("test session is the author's session");
      if (!run.cmd || !run.output) return unknown("test command or output missing");
      if (run.result !== "pass") return block(`test result is ${run.result ?? "missing"}, not pass`);
      if (!run.ranAt) return unknown("test did not record whether it ran at H or T2");
      if (run.ranAt !== "H" && run.ranAt !== "T2") return block(`test ran at ${run.ranAt}, not H or T2`);
      return pass(`session ${run.session} ran ${run.cmd} at ${run.ranAt}`);
    },
  },
  {
    id: 7,
    key: "independent-review",
    label: "Independent review",
    phase: "pre-merge",
    evaluate(facts) {
      const review = facts.review;
      const range = facts.range;
      if (!review) return unknown("review facts missing");
      if (!range?.base || !range?.head) return unknown("review range needs the PR base and head");
      if (!review.reviewer || !review.author) return unknown("review reviewer or author missing");
      if (review.reviewer === review.author) return block("reviewer is the author's session");
      if (review.requestChangesOpen === undefined) return unknown("request-changes state is missing");
      if (review.requestChangesOpen) return block("request-changes thread is still open");
      if (!review.receipt) return unknown("review receipt missing");
      const expected = `${range.base}..${range.head}`;
      if (review.range !== expected) return block(`review range ${review.range ?? "missing"}, not ${expected}`);
      if (review.verdict !== "APPROVE") return block(`review verdict is ${review.verdict ?? "missing"}, not APPROVE`);
      return pass(`reviewer ${review.reviewer} approved ${expected} in ${review.receipt}`);
    },
  },
  {
    id: 8,
    key: "live-proof",
    label: "Live proof",
    phase: "pre-merge",
    evaluate(facts) {
      if (!needsLiveProof(facts)) return pass("omitted: no user-visible paths");
      const proof = facts.liveProof;
      if (!proof?.artifact) return unknown("user-visible paths need a live-proof artifact");
      if (proof.kind !== "skill" && proof.kind !== "script") return unknown(`live-proof kind ${proof.kind ?? "missing"} is not skill or script`);
      return pass(`${proof.kind} ${proof.artifact}`);
    },
  },
  {
    id: 9,
    key: "no-stop",
    label: "No stop",
    phase: "pre-merge",
    evaluate(facts) {
      const stop = facts.stop || {};
      const labels = facts.pr?.labels;
      if (!Array.isArray(labels)) return unknown("PR labels missing");
      if (stop.hold || labels.includes("HOLD")) return block("HOLD is set");
      if (stop.gateBan) return block(`gate ban: ${stop.gateBan}`);
      if (stop.ownerGate || labels.includes("owner-gate")) return ownerGate("owner gate is set");
      return pass("no HOLD, gate ban, or owner gate");
    },
  },
  {
    id: 10,
    key: "card",
    label: "Verdict card",
    phase: "pre-merge",
    evaluate(facts) {
      const card = facts.card;
      if (!card) return unknown("card not built");
      const unknownLanes = card.unknownAngles || unknownAngleKeys(facts.angles);
      if (unknownLanes.length) return block(`unknown angle lane: ${unknownLanes.join(", ")}`);
      if (card.missing?.length) return unknown(`missing: ${card.missing.join(", ")}`);
      return pass("all card fields present");
    },
  },
  {
    id: 11,
    key: "stale",
    label: "Base freshness",
    phase: "pre-merge",
    evaluate(facts) {
      const base = facts.base;
      if (!base?.expected || !base?.current) return unknown("expected or current base missing");
      if (base.current !== base.expected) return stale(`base moved to ${base.current}`);
      return pass("no");
    },
  },
  {
    id: 12,
    key: "post-merge-audit",
    label: "Post-merge audit",
    phase: "post-merge",
    evaluate() {
      return pending("merge-guard.js checks state MERGED, that the merge tree equals T2, and that the merge commit is an ancestor of origin/dev/build; a mismatch sets HOLD and never reverts");
    },
  },
  {
    id: 13,
    key: "preflight",
    label: "Preflight",
    phase: "merge-time",
    evaluate(facts) {
      const number = facts.pr?.number ?? "<n>";
      const login = facts.actor ?? "<login>";
      return pending(`scripts/autopilot/preflight.sh ${number} --as ${login} recomputes D, H, T2, the gate stamp, card id, receipt, and stop state; it exits 0 only then MERGE-READY, and it never runs a merge`);
    },
  },
];

function evaluateConditions(facts) {
  return CONDITIONS.map((condition) => {
    const verdict = condition.evaluate(facts);
    return {
      id: condition.id,
      key: condition.key,
      label: condition.label,
      phase: condition.phase,
      status: verdict.status,
      reason: verdict.reason,
    };
  });
}

function angleBlocker(angles) {
  if (!angles) return { tier: "UNKNOWN", reason: "angle verdicts missing" };
  let unknownLane = null;
  for (const key of ANGLE_LANES) {
    const entry = angles[key];
    if (!entry) {
      unknownLane ??= { tier: "UNKNOWN", reason: `angle ${key} missing` };
      continue;
    }
    if (Object.prototype.hasOwnProperty.call(entry, "omitted")) {
      const why = typeof entry.omitted === "string" ? entry.omitted.trim() : "";
      if (!why) unknownLane ??= { tier: "UNKNOWN", reason: `angle ${key} omitted without a reason` };
      continue;
    }
    if (entry.status === "BLOCK") return { tier: "BLOCK", reason: `angle ${key}: ${entry.evidence || "blocked"}` };
    if (entry.status !== "PASS") {
      unknownLane ??= { tier: "UNKNOWN", reason: `angle ${key}: ${entry.evidence || entry.status || "unknown"}` };
    }
  }
  return unknownLane;
}

function recommendWithReason(conditions, angles) {
  const pre = conditions.filter((condition) => condition.phase === "pre-merge" || condition.phase === undefined);
  const lane = angleBlocker(angles);
  const first = (statuses) => pre.find((condition) => statuses.includes(condition.status));
  const reasonOf = (condition) => condition.reason || `${condition.id} ${condition.key}`;

  const blocked = first(["BLOCK"]);
  if (blocked) return { recommendation: "BLOCKED", reason: reasonOf(blocked) };
  if (lane?.tier === "BLOCK") return { recommendation: "BLOCKED", reason: lane.reason };

  const gated = first(["OWNER-GATE"]);
  if (gated) return { recommendation: "OWNER-GATE", reason: reasonOf(gated) };

  const unresolved = first(["STALE", "UNKNOWN"]);
  if (unresolved) return { recommendation: "UNKNOWN", reason: reasonOf(unresolved) };
  if (lane?.tier === "UNKNOWN") return { recommendation: "UNKNOWN", reason: lane.reason };

  return { recommendation: "MERGE-READY", reason: "all pre-merge conditions and angle lanes pass" };
}

function recommend(conditions, angles) {
  return recommendWithReason(conditions, angles).recommendation;
}

module.exports = {
  CONDITIONS,
  evaluateConditions,
  recommend,
  recommendWithReason,
  ANGLE_LANES,
  TRUST,
  COVERS,
  trustHits,
  needsLiveProof,
};
