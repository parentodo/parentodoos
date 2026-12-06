"use strict";

const { createHash } = require("node:crypto");
const { ANGLE_LANES, evaluateConditions, recommendWithReason, trustHits, needsLiveProof } = require("./pr-conditions");

const CARD_FIELDS = ["pr", "base", "head", "tree", "gate", "receipt"];

const DESIGNER_FIELDS = ["whatChanges", "screens", "tested", "safeToMerge"];

const REQUIRED_FIELDS = [
  ["base D", (facts) => facts.range?.base],
  ["head H", (facts) => facts.range?.head],
  ["merge tree T2", (facts) => facts.merge?.tree],
  ["gate kind", (facts) => facts.gate?.kind],
  ["gate stamp", (facts) => facts.gate?.stamp],
  ["independent test", (facts) => facts.test?.session],
  ["independent review", (facts) => facts.review?.reviewer],
  ["card time", (facts) => facts.cardTime],
];

function cardId(parts = {}) {
  const text = CARD_FIELDS.map((key) => {
    const value = parts[key];
    return value === undefined || value === null ? "" : String(value);
  }).join("|");
  return createHash("sha256").update(text).digest("hex").slice(0, 16);
}

// The card writes the receipt path percent-encoded, so a space or a percent sign cannot end or alter the receipt= token
// a reader takes up to the next space. The Card-Id hashes the decoded path.
function encodeReceipt(path) {
  return String(path).replace(/[%\s]/g, encodeURIComponent);
}

function decodeReceipt(token) {
  try {
    return decodeURIComponent(token);
  } catch {
    return token;
  }
}

function missingFields(facts) {
  const missing = REQUIRED_FIELDS.filter(([, get]) => !get(facts)).map(([label]) => label);
  if (needsLiveProof(facts) && !facts.liveProof?.artifact) missing.push("live proof");
  if (DESIGNER_FIELDS.some((key) => !facts.designer?.[key])) missing.push("designer block");
  return missing;
}

function normalizeAngles(angles) {
  return ANGLE_LANES.map((key) => {
    const entry = angles?.[key];
    if (!entry) return { key, status: "UNKNOWN" };
    if (Object.prototype.hasOwnProperty.call(entry, "omitted")) return { key, omitted: entry.omitted };
    return { key, status: entry.status || "UNKNOWN", evidence: entry.evidence || "" };
  });
}

function mergeActor(facts) {
  const owner = "owner (maceopark)";
  if (facts.pr?.author !== "enjay99") return owner;
  if (trustHits(facts).length) return owner;
  if (facts.stop?.ownerGate) return owner;
  const labels = facts.pr?.labels || [];
  if (labels.includes("owner-gate") || labels.includes("HOLD")) return owner;
  return `${owner} | designer (enjay99)`;
}

function buildCard(facts) {
  const missing = missingFields(facts);
  const angles = normalizeAngles(facts.angles);
  const unknownAngles = Object.keys(facts.angles || {}).filter((key) => !ANGLE_LANES.includes(key));
  const conditions = evaluateConditions({ ...facts, card: { missing, angles, unknownAngles } });
  const { recommendation, reason } = recommendWithReason(conditions, facts.angles);
  const base = facts.range?.base || facts.base?.expected || "";
  const head = facts.range?.head || "";
  const tree = facts.merge?.tree || "";
  const gate = facts.gate || {};
  const current = facts.base?.current ?? null;
  const isStale = Boolean(facts.base?.expected && current && current !== facts.base.expected);

  return {
    recommendation,
    reason,
    cardId: cardId({ pr: facts.pr?.number, base, head, tree, gate: gate.stamp, receipt: facts.review?.receipt }),
    base,
    head,
    tree,
    cardTime: facts.cardTime ?? "",
    gate: { kind: gate.kind ?? null, pass: gate.pass === true, stamp: gate.stamp ?? null },
    skip: [...(gate.skips || [])],
    test: facts.test || {},
    review: facts.review || {},
    liveProof: facts.liveProof || { needed: false, kind: null, artifact: null },
    angles,
    followups: [...(facts.followups || [])],
    ownerQuestions: [...(facts.ownerQuestions || [])],
    stale: { isStale, current },
    conditions,
    missing,
    designer: facts.designer || {},
    mergeActor: mergeActor(facts),
  };
}

function listing(values) {
  return values && values.length ? values.join(", ") : "none";
}

function renderAngle(entry) {
  if (Object.prototype.hasOwnProperty.call(entry, "omitted")) return `- ${entry.key}: omitted: ${entry.omitted}`;
  const evidence = entry.evidence ? ` ${entry.evidence}` : "";
  return `- ${entry.key}: ${entry.status || "UNKNOWN"}${evidence}`;
}

function renderDesignerBlock(designer = {}) {
  return [
    `- What changes: ${designer.whatChanges || "not provided"}`,
    `- Screens / Figma: ${designer.screens || "not provided"}`,
    `- Tested / Not covered: ${designer.tested || "not provided"}`,
    `- Safe to merge: ${designer.safeToMerge || "no - run the preflight before you click"}`,
  ];
}

function renderStale(stale) {
  if (stale.current === null || stale.current === undefined) return "unknown";
  return stale.isStale ? `base moved to ${stale.current}` : "no";
}

function renderCard(card) {
  return [
    "Autopilot verdict",
    `Recommendation: ${card.recommendation}`,
    `Card-Id: ${card.cardId}`,
    `Base D: ${card.base}`,
    `Head H: ${card.head}`,
    `Merge tree T2: ${card.tree}`,
    `Card time: ${card.cardTime}`,
    `Gate: ${card.gate.kind ?? "none"} ${card.gate.pass ? "pass" : "fail"} stamp=${card.gate.stamp ?? "none"}`,
    `Skip: ${listing(card.skip)}`,
    `Independent test: session=${card.test.session ?? "none"} cmd=${card.test.cmd ?? "none"} output=${card.test.output ?? "none"}`,
    `Independent review: reviewer=${card.review.reviewer ?? "none"} receipt=${card.review.receipt == null ? "none" : encodeReceipt(card.review.receipt)} range=${card.review.range ?? `${card.base}..${card.head}`} verdict=${card.review.verdict ?? "none"}`,
    `Live proof: ${card.liveProof.kind ?? "none"} artifact=${card.liveProof.artifact ?? "none"}`,
    "Angles:",
    ...card.angles.map(renderAngle),
    `Follow-ups: ${listing(card.followups)}`,
    `Open owner questions: ${listing(card.ownerQuestions)}`,
    `Stale: ${renderStale(card.stale)}`,
    "Checks:",
    ...card.conditions.map((condition) => `- ${condition.id} ${condition.key} ${condition.status}${condition.reason ? ` ${condition.reason}` : ""}`),
    `Merge actor: ${card.mergeActor}`,
    "For the designer:",
    ...renderDesignerBlock(card.designer),
  ].join("\n");
}

module.exports = { cardId, encodeReceipt, decodeReceipt, buildCard, renderCard, renderDesignerBlock };
