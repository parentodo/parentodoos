"use strict";
const fs = require("node:fs");

const SIX_HOURS_MS = 6 * 60 * 60 * 1000;
const SPEC_TYPES = new Set(["feat", "fix", "docs", "chore", "design"]);
const SLUG = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const CLAIM = /<!--\s*autopilot:claim issue=(\d+) lane=(\S+) machine=(\S+) retry=(\d+)\s*-->/;

function loadWorkAreas(file) {
  return fs
    .readFileSync(file, "utf8")
    .split("\n")
    .map((line) => line.replace(/#.*$/, "").trim())
    .filter(Boolean);
}

function listArgv(repo, label, limit) {
  return ["gh","issue","list","--repo",repo,"--state","open","--label",label,"--json","number,title,body,state,labels,createdAt,url,comments,assignees","--jq","map({number,title,body,state,labels:[.labels[].name],createdAt,url,comments:[.comments[]|{body,createdAt}],assignedTo:[.assignees[].login]})","--limit",String(limit)];
}

function scanIssues(exec, { repo, limit = 100 }) {
  // A claim removes ready-for-agent, so a running issue leaves the ready list; scan both or a stale claim could never
  // come back into view to be reclaimed.
  const byNumber = new Map();
  for (const label of ["ready-for-agent", "agent:running"]) {
    for (const raw of JSON.parse(exec(listArgv(repo, label, limit)))) {
      const issue = parseIssue(raw);
      if (!byNumber.has(issue.number)) byNumber.set(issue.number, issue);
    }
  }
  return [...byNumber.values()];
}

function parseIssue(raw) {
  const labels = (raw.labels || []).map((label) => (typeof label === "string" ? label : label.name)).filter(Boolean);
  return {
    number: raw.number,
    title: raw.title || "",
    body: raw.body || "",
    state: raw.state || "OPEN",
    labels,
    assignedTo: Array.isArray(raw.assignedTo) ? raw.assignedTo.slice() : [],
    openBlockers: raw.openBlockers || 0,
    comments: (raw.comments || []).map((comment) => ({ body: comment.body || "", createdAt: comment.createdAt || null })),
    createdAt: raw.createdAt || null,
    url: raw.url || "",
  };
}

function unfenced(body) {
  let fenced = false;
  return String(body || "")
    .split("\n")
    .filter((line) => {
      if (/^\s*```/.test(line)) {
        fenced = !fenced;
        return false;
      }
      return !fenced;
    })
    .join("\n");
}

function field(body, name) {
  const pattern = new RegExp(`^${name}:\\s*(.*)$`);
  let value = "";
  for (const line of String(body || "").split("\n")) {
    const match = line.trim().match(pattern);
    if (match) value = match[1].trim();
  }
  return value;
}

const SPEC_KEYS = /^(Area|Type|Slug|Acceptance|Blocked by|Part of):/;
const SECTION_KEY = /^[A-Z][A-Za-z ]*:/;
const GIVEN_WHEN_THEN = /^(Given|When|Then|And|But)\b/;

function acceptanceBlock(body) {
  const lines = String(body || "").split("\n");
  let fenced = false;
  let start = -1;
  for (let i = 0; i < lines.length; i += 1) {
    if (/^\s*```/.test(lines[i])) {
      fenced = !fenced;
      continue;
    }
    if (!fenced && lines[i].trim() === "Acceptance:") {
      start = i;
      break;
    }
  }
  if (start < 0) return "";
  fenced = false;
  const block = [];
  for (let i = start + 1; i < lines.length; i += 1) {
    const line = lines[i].trim();
    if (/^\s*```/.test(line)) {
      fenced = !fenced;
      continue;
    }
    if (!fenced && (SPEC_KEYS.test(line) || /^#{1,6}\s/.test(line) || (SECTION_KEY.test(line) && !GIVEN_WHEN_THEN.test(line)))) break;
    if (line) block.push(line);
  }
  return block.join("\n");
}

function specOf(body, workAreas) {
  const spec = unfenced(body);
  const area = field(spec, "Area");
  const type = field(spec, "Type");
  const slug = field(spec, "Slug");
  const acceptance = field(spec, "Acceptance") || acceptanceBlock(body);
  const missing = [];
  if (!area) missing.push("Area");
  else if (workAreas && !(workAreas instanceof Set ? workAreas.has(area) : workAreas.includes(area))) missing.push("area-not-in-work-areas");
  if (!SPEC_TYPES.has(type)) missing.push("Type");
  if (!SLUG.test(slug)) missing.push("Slug");
  if (!acceptance) missing.push("Acceptance");
  return { area, type, slug, acceptance, missing, complete: missing.length === 0 };
}

function claimMarker({ number, lane, machine, retry }) {
  return `<!-- autopilot:claim issue=${number} lane=${lane} machine=${machine} retry=${retry} -->`;
}

function parseClaim(text) {
  const match = String(text || "").match(CLAIM);
  if (!match) return null;
  return { number: Number(match[1]), lane: match[2], machine: match[3], retry: Number(match[4]) };
}

function findClaim(issue) {
  const entries = [];
  const add = (body, createdAt) => {
    const claim = parseClaim(body);
    if (claim) entries.push({ ...claim, createdAt: createdAt || null, position: entries.length });
  };
  add(issue.body, issue.createdAt);
  for (const comment of issue.comments || []) add(comment.body, comment.createdAt);
  if (entries.length === 0) return null;
  const time = (entry) => {
    const parsed = Date.parse(entry.createdAt);
    return Number.isNaN(parsed) ? null : parsed;
  };
  let best = entries[0];
  for (let i = 1; i < entries.length; i += 1) {
    const next = entries[i];
    const bestTime = time(best);
    const nextTime = time(next);
    let wins;
    if (bestTime === null && nextTime === null) wins = next.position > best.position;
    else if (bestTime === null) wins = true;
    else if (nextTime === null) wins = false;
    else if (bestTime !== nextTime) wins = nextTime > bestTime;
    else wins = next.position > best.position;
    if (wins) best = next;
  }
  return { number: best.number, lane: best.lane, machine: best.machine, retry: best.retry, createdAt: best.createdAt };
}

function claimIsStale(claim, nowMs, ttlMs) {
  if (!claim || !claim.createdAt) return false;
  const parsed = Date.parse(claim.createdAt);
  if (Number.isNaN(parsed)) return false;
  return nowMs - parsed >= ttlMs;
}

function filterIssues(issues, { workAreas, now = new Date(), claimTtlMs = SIX_HOURS_MS, openBlockers } = {}) {
  const countBlockers = openBlockers || ((issue) => issue.openBlockers ?? 0);
  const nowMs = now instanceof Date ? now.getTime() : now;
  const result = { eligible: [], needsInfo: [], skipped: [] };
  for (const issue of issues) {
    if (issue.state !== "OPEN") {
      result.skipped.push({ issue, reason: "closed" });
      continue;
    }
    const claim = findClaim(issue);
    const running = issue.labels.includes("agent:running");
    const ready = issue.labels.includes("ready-for-agent");
    let reclaim = false;
    if (claim) {
      if (!claimIsStale(claim, nowMs, claimTtlMs)) {
        result.skipped.push({ issue, reason: "claimed" });
        continue;
      }
      if (!running && !ready) {
        result.skipped.push({ issue, reason: "stale-claim-without-running" });
        continue;
      }
      reclaim = true;
    } else if (running) {
      result.skipped.push({ issue, reason: "running-without-claim" });
      continue;
    } else if (!ready) {
      result.skipped.push({ issue, reason: "not-ready-for-agent" });
      continue;
    }
    if (!reclaim && issue.assignedTo.length > 0) {
      result.skipped.push({ issue, reason: "assigned" });
      continue;
    }
    const spec = specOf(issue.body, workAreas);
    if (!spec.complete) {
      result.needsInfo.push({ issue, missing: spec.missing });
      continue;
    }
    if (countBlockers(issue) > 0) {
      result.skipped.push({ issue, reason: "blocked" });
      continue;
    }
    result.eligible.push({ issue, spec, claim: reclaim ? claim : null, reclaim });
  }
  return result;
}

module.exports = {
  SIX_HOURS_MS,
  loadWorkAreas,
  scanIssues,
  parseIssue,
  specOf,
  claimMarker,
  parseClaim,
  findClaim,
  claimIsStale,
  filterIssues,
};
