"use strict";

function timeOf(item) {
  const parsed = Date.parse(item.issue.createdAt);
  return Number.isNaN(parsed) ? -Infinity : parsed;
}

function oldest(a, b) {
  const ta = timeOf(a);
  const tb = timeOf(b);
  if (ta < tb) return -1;
  if (ta > tb) return 1;
  return a.issue.number - b.issue.number;
}

function newest(a, b) {
  const ta = timeOf(a);
  const tb = timeOf(b);
  if (ta > tb) return -1;
  if (ta < tb) return 1;
  return a.issue.number - b.issue.number;
}

function priority(item) {
  const labels = item.issue.labels || [];
  if (labels.includes("priority:high")) return 3;
  if (labels.includes("priority:medium")) return 2;
  if (labels.includes("priority:low")) return 1;
  return 0;
}

function small(item) {
  return (item.issue.labels || []).includes("size:small") ? 0 : 1;
}

function rank(eligible, order) {
  const copy = eligible.slice();
  if (order === "oldest") return copy.sort(oldest);
  if (order === "newest") return copy.sort(newest);
  if (order === "priority") return copy.sort((a, b) => priority(b) - priority(a) || oldest(a, b));
  if (order === "small") return copy.sort((a, b) => small(a) - small(b) || oldest(a, b));
  throw new Error(`unknown order: ${order}`);
}

function pickNext(eligible, { order = "oldest", capacity = true } = {}) {
  if (capacity === false) return null;
  return rank(eligible, order)[0] || null;
}

module.exports = { rank, pickNext };
