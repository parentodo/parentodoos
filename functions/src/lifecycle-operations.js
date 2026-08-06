const crypto = require("crypto");

const MAX_WRITES = 400;
const OPERATION_STATES = Object.freeze({ PREPARED: "prepared", GENERATING_TARGETS: "generatingTargets", RUNNING: "running", RETRYABLE: "retryable", FINALIZING: "finalizing", COMPLETED: "completed", FAILED_PERMANENT: "failedPermanent" });

function stable(value) {
  if (value === undefined) return null;
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) return value.map(stable);
  return Object.keys(value).sort().reduce((out, key) => { out[key] = stable(value[key]); return out; }, {});
}
function digest(value) { return crypto.createHash("sha256").update(JSON.stringify(stable(value))).digest("hex"); }
function deterministicOperationId(kind, familyId, subject, guideVersion = null, publicationHash = null, payloadHash = null) {
  const identity = kind && typeof kind === "object" ? kind : { kind, family: familyId, subject, guide: guideVersion, version: guideVersion, publicationHash, payloadHash };
  return `operation-${digest(identity)}`;
}
function deterministicActivityId(operationId, markerId) { return `activity-${digest({ operationId, markerId }).slice(0, 40)}`; }
function deterministicMarkerId(operationId, targetId) { return `marker-${digest({ operationId, targetId }).slice(0, 40)}`; }
function targetOrdinal(ordinal) { return String(ordinal).padStart(12, "0"); }
function targetRows({ operationId, targets = [], targetHashes = {} }) {
  return [...new Set((targets || []).filter((id) => typeof id === "string"))].sort().map((targetId, ordinal) => ({
    ordinal, targetId, markerId: deterministicMarkerId(operationId, targetId), hash: targetHashes[targetId] || null,
  }));
}
function chunkTargets(targets, limit = MAX_WRITES - 2) {
  const sorted = [...new Set((targets || []).filter((id) => typeof id === "string"))].sort();
  if (!Number.isInteger(limit) || limit < 1 || limit > MAX_WRITES - 2) throw new Error("invalid_chunk_limit");
  const chunks = []; for (let i = 0; i < sorted.length; i += limit) chunks.push(sorted.slice(i, i + limit)); return chunks;
}
function operationManifest({ operationId, type, targets = [], targetHashes = {}, createdAt, revision = null, payloadHash = null }) {
  const rows = targetRows({ operationId, targets, targetHashes });
  return { operationId, type, state: OPERATION_STATES.PREPARED, revision, payloadHash, cursor: 0, targetCount: rows.length, manifestDigest: digest(rows), createdAt: createdAt || null, updatedAt: createdAt || null, lease: null, attempt: 0, failure: null, counters: { targets: rows.length, completed: 0, skipped: 0, effects: 0, markers: 0, writes: 1, manifestDigest: digest(rows) } };
}
function effectWriteCount({ operation = 1, marker = 1, activity = 0, cursor = 1, lease = 1 } = {}) { return operation + marker + activity + cursor + lease; }
function operationChunk({ manifest, targets = [], cursor = manifest.cursor || 0, requested = MAX_WRITES }) {
  const available = MAX_WRITES - 1;
  const rows = targets;
  const count = Math.min(Math.max(1, requested), available);
  const selected = rows.slice(cursor, cursor + count);
  return {
    cursor,
    nextCursor: cursor + selected.length,
    targets: selected,
    writes: selected.length + 1,
    overhead: 1,
    withinLimit: selected.length + 1 <= MAX_WRITES,
    complete: cursor + selected.length >= (manifest.targetCount ?? rows.length),
  };
}
function leaseFor(operationId, owner, now, ttlMs = 60000) { return { operationId, owner, acquiredAt: now, expiresAt: new Date(new Date(now).getTime() + ttlMs) }; }
function leaseAvailable(lease, now) { return !lease || !lease.expiresAt || new Date(lease.expiresAt).getTime() <= new Date(now).getTime(); }
function validateManifestMarkers(manifest, markers = {}) { return Object.values(markers).length === manifest.targetCount && Object.values(markers).every((marker) => marker.status === "complete"); }
function retryState(error, attempts = 0) { return { state: attempts >= 5 ? OPERATION_STATES.FAILED_PERMANENT : OPERATION_STATES.RUNNING, failure: { message: String(error?.message || error), attempts } }; }
function retryBackoff(attempt, now = new Date(), baseMs = 1000, maxMs = 300000) {
  const safeAttempt = Math.max(0, Math.floor(Number(attempt) || 0));
  return new Date(new Date(now).getTime() + Math.min(maxMs, baseMs * (2 ** safeAttempt)));
}

function retryableOperation(error, attempt, now = new Date()) {
  const nextAttempt = Math.max(0, Math.floor(Number(attempt) || 0)) + 1;
  return {
    state: nextAttempt >= 5 ? OPERATION_STATES.FAILED_PERMANENT : OPERATION_STATES.RETRYABLE,
    attempt: nextAttempt,
    next_retry_at: nextAttempt >= 5 ? null : retryBackoff(nextAttempt - 1, now),
    failure: { message: String(error?.message || error), attempt: nextAttempt, at: now },
  };
}

function canClaimLease(operation = {}, owner, now = new Date()) {
  return Boolean(owner) && (!operation.lease || operation.lease.owner === owner || leaseAvailable(operation.lease, now));
}

module.exports = { MAX_WRITES, OPERATION_STATES, stable, digest, deterministicOperationId, deterministicActivityId, deterministicMarkerId, targetOrdinal, targetRows, chunkTargets, operationManifest, operationChunk, effectWriteCount, leaseFor, leaseAvailable, validateManifestMarkers, retryState, retryBackoff, retryableOperation, canClaimLease };
