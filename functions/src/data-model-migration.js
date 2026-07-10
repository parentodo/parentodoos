const { stable, digest } = require("./lifecycle-operations");

const MIGRATION_VERSION = 2;
const LEGACY_ALIASES = Object.freeze({ subscribed_at: ["subscribed_at", "started_at"], anchor_ref: ["anchor_ref", "anchorRef"], anchor_offset: ["anchor_offset", "anchorOffset"] });
function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
function firstUnambiguous(doc, fields) {
  const values = fields.map((field) => doc[field]).filter((value) => value !== undefined && value !== null);
  if (!values.length || values.some((value) => !same(value, values[0]))) return { value: values[0], ambiguous: values.length > 1 };
  return { value: values[0], ambiguous: false };
}
function isStrictCivilDate(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T12:00:00.000Z`);
  return !Number.isNaN(date.getTime()) && `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, "0")}-${String(date.getUTCDate()).padStart(2, "0")}` === value;
}
function canonicalWindow(doc = {}) {
  const start = doc.window_start; const end = doc.window_end;
  if ((start == null) !== (end == null) || (start != null && (!isStrictCivilDate(start) || !isStrictCivilDate(end)))) return null;
  return start == null ? null : { start, end };
}
function canonicalSubscription(doc = {}) {
  const result = {};
  for (const [name, aliases] of Object.entries(LEGACY_ALIASES)) result[name] = firstUnambiguous(doc, aliases).value ?? null;
  const window = canonicalWindow(doc);
  return { ...result, window_start: window?.start || null, window_end: window?.end || null };
}
function migrationMarkerId(collection, documentId) { return `migration-${digest({ collection, documentId }).slice(0, 40)}`; }
function quarantinePath(collection, documentId) { return `${collection}/${documentId}`; }
function planDocumentMigration({ collection, documentId, before = {}, now = new Date(), runId = null, sourceRevision = before.revision ?? null }) {
  const markerId = migrationMarkerId(collection, documentId); const sourceHash = digest(before); const canonical = canonicalSubscription(before); const fields = {};
  let reason = null;
  if (!documentId || typeof documentId !== "string") reason = "missing_document_id";
  if (before.updated_by == null && before.created_by == null && before.actor_id == null) reason = "missing_actor";
  for (const [name, aliases] of Object.entries(LEGACY_ALIASES)) {
    const found = firstUnambiguous(before, aliases);
    if (found.ambiguous) reason = reason || `${name}_alias_mismatch`;
    else if (found.value !== undefined && before[name] === undefined) fields[name] = found.value;
  }
  const window = canonicalWindow(before);
  if ((before.window_start !== undefined || before.window_end !== undefined) && !window) reason = reason || "invalid_top_level_window_pair";
  if (window) {
    if (before.shift_intent == null || before.shift_intent.kind !== "pinned"
      || before.shift_intent.start !== window.start || before.shift_intent.end !== window.end) {
      fields.shift_intent = { kind: "pinned", start: window.start, end: window.end };
    }
  }
  if (reason) return {
    collection, documentId, markerId, sourceHash, status: "quarantine", reason,
    quarantinePath: quarantinePath(collection, documentId), canonical, checkpoint: markerId,
    counter: { scanned: 1, migrated: 0, skippedAlreadyMarked: 0, conflictSkip: 0, quarantined: 1 },
    updatedAt: now, marker: { version: MIGRATION_VERSION, runId, sourceRevision, sourceHash },
  };
  const migrated = Object.keys(fields).length > 0;
  return {
    collection, documentId, markerId, sourceHash, status: migrated ? "planned" : "noop",
    fields, canonical, checkpoint: markerId,
    counter: { scanned: 1, migrated: migrated ? 1 : 0, skippedAlreadyMarked: migrated ? 0 : 1, conflictSkip: 0, quarantined: 0 },
    migratedHash: digest({ ...before, ...fields }), updatedAt: now,
    marker: { version: MIGRATION_VERSION, runId, sourceRevision, sourceHash },
  };
}
function planMigration({ collection, documents = [], now = new Date(), runId = null }) {
  const rows = documents.map((doc) => planDocumentMigration({ collection, documentId: doc.id, before: doc, now, runId }));
  const counters = rows.reduce((out, row) => { Object.keys(out).forEach((key) => { out[key] += row.counter[key] || 0; }); return out; }, { scanned: 0, migrated: 0, skippedAlreadyMarked: 0, conflictSkip: 0, quarantined: 0 });
  return { collection, rows, counters, checkpoint: rows.at(-1)?.checkpoint || null };
}
module.exports = { MIGRATION_VERSION, LEGACY_ALIASES, isStrictCivilDate, canonicalWindow, canonicalSubscription, migrationMarkerId, quarantinePath, planDocumentMigration, planMigration };
