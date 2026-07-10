const crypto = require("crypto");
const { stable, digest } = require("./lifecycle-operations");

const LEGACY_ALIASES = Object.freeze({ subscribed_at: ["subscribed_at", "started_at"], anchor_ref: ["anchor_ref", "anchorRef"], anchor_offset: ["anchor_offset", "anchorOffset"], guide_version: ["guide_version", "version"], guide_hash: ["guide_hash", "hash"] });
function firstDefined(doc, fields) { return fields.map((field) => doc[field]).find((value) => value !== undefined && value !== null); }
function canonicalWindow(doc = {}) {
  if (typeof doc.window_start !== "string" || typeof doc.window_end !== "string") return null;
  return { start: doc.window_start, end: doc.window_end };
}
function canonicalSubscription(doc = {}) {
  const window = canonicalWindow(doc);
  return { guide_version: firstDefined(doc, LEGACY_ALIASES.guide_version), guide_hash: firstDefined(doc, LEGACY_ALIASES.guide_hash), subscribed_at: firstDefined(doc, LEGACY_ALIASES.subscribed_at), anchor_ref: firstDefined(doc, LEGACY_ALIASES.anchor_ref), anchor_offset: firstDefined(doc, LEGACY_ALIASES.anchor_offset), window_start: window?.start || null, window_end: window?.end || null };
}
function migrationMarkerId(collection, documentId) { return `migration-${digest({ collection, documentId }).slice(0, 40)}`; }
function planDocumentMigration({ collection, documentId, before = {}, now = new Date() }) {
  const markerId = migrationMarkerId(collection, documentId);
  const sourceHash = digest(before);
  const canonical = canonicalSubscription(before);
  const hasWindowAlias = before.windowStart !== undefined || before.windowEnd !== undefined;
  if (before.subscribed_at != null && before.started_at != null && JSON.stringify(before.subscribed_at) !== JSON.stringify(before.started_at)) {
    return { collection, documentId, markerId, sourceHash, status: "quarantine", reason: "subscription_alias_mismatch", canonical, checkpoint: markerId, counter: { scanned: 1, migrated: 0, quarantined: 1 } };
  }
  if (hasWindowAlias || (before.window_start !== undefined && before.window_end === undefined) || (before.window_end !== undefined && before.window_start === undefined)) {
    return { collection, documentId, markerId, sourceHash, status: "quarantine", reason: "window_must_be_top_level_pair", canonical, checkpoint: markerId, counter: { scanned: 1, migrated: 0, quarantined: 1 } };
  }
  const fields = {};
  for (const [name, aliases] of Object.entries(LEGACY_ALIASES)) {
    const value = firstDefined(before, aliases);
    if (value !== undefined && value !== null && before[name] === undefined) fields[name] = value;
  }
  return { collection, documentId, markerId, sourceHash, status: Object.keys(fields).length ? "planned" : "noop", fields, canonical, checkpoint: markerId, counter: { scanned: 1, migrated: Object.keys(fields).length ? 1 : 0, quarantined: 0 }, migratedHash: crypto.createHash("sha256").update(JSON.stringify(stable({ ...before, ...fields }))).digest("hex"), updatedAt: now };
}
function planMigration({ collection, documents = [], now = new Date() }) {
  const rows = documents.map((doc) => planDocumentMigration({ collection, documentId: doc.id, before: doc, now }));
  return { collection, rows, counters: rows.reduce((out, row) => { out.scanned += row.counter.scanned; out.migrated += row.counter.migrated; out.quarantined += row.counter.quarantined; return out; }, { scanned: 0, migrated: 0, quarantined: 0 }), checkpoint: rows.at(-1)?.checkpoint || null };
}
module.exports = { LEGACY_ALIASES, canonicalWindow, canonicalSubscription, migrationMarkerId, planDocumentMigration, planMigration };
