const crypto = require("crypto");

const MAX_WRITES = 400;
const OPERATION_STATES = Object.freeze({ PENDING: "pending", RUNNING: "running", RETRYABLE: "retryable", FINALIZING: "finalizing", COMPLETE: "complete", FAILED: "failed" });

function stable(value) {
  if (value === undefined) return null;
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) return value.map(stable);
  return Object.keys(value).sort().reduce((out, key) => { out[key] = stable(value[key]); return out; }, {});
}
function digest(value) { return crypto.createHash("sha256").update(JSON.stringify(stable(value))).digest("hex"); }
function deterministicOperationId(type, scope, target) { return `${type}-${digest({ scope, target }).slice(0, 32)}`; }
function deterministicActivityId(operationId, markerId) { return `activity-${digest({ operationId, markerId }).slice(0, 40)}`; }
function deterministicMarkerId(operationId, targetId) { return `marker-${digest({ operationId, targetId }).slice(0, 40)}`; }
function chunkTargets(targets, limit = MAX_WRITES - 2) {
  const sorted = [...new Set((targets || []).filter((id) => typeof id === "string"))].sort();
  if (!Number.isInteger(limit) || limit < 1 || limit > MAX_WRITES - 2) throw new Error("invalid_chunk_limit");
  const chunks = [];
  for (let i = 0; i < sorted.length; i += limit) chunks.push(sorted.slice(i, i + limit));
  return chunks;
}
function operationManifest({ operationId, type, targets = [], targetHashes = {}, createdAt }) {
  const targetManifest = [...new Set(targets)].sort().map((targetId) => ({ targetId, markerId: deterministicMarkerId(operationId, targetId), hash: targetHashes[targetId] || null }));
  return { operationId, type, state: OPERATION_STATES.PENDING, cursor: 0, targetManifest, targetCount: targetManifest.length, createdAt: createdAt || null, updatedAt: createdAt || null, lease: null, failure: null };
}
function operationChunk({ manifest, cursor = manifest.cursor || 0, requested = MAX_WRITES }) {
  const available = MAX_WRITES - 2;
  const count = Math.min(Math.max(1, requested), available);
  const targets = manifest.targetManifest.slice(cursor, cursor + count);
  return { cursor, nextCursor: cursor + targets.length, targets, writes: targets.length + 2, overhead: 2, withinLimit: targets.length + 2 <= MAX_WRITES, complete: cursor + targets.length >= manifest.targetManifest.length };
}
function leaseFor(operationId, owner, now, ttlMs = 60000) { return { operationId, owner, acquiredAt: now, expiresAt: new Date(new Date(now).getTime() + ttlMs) }; }
function leaseAvailable(lease, now) { return !lease || !lease.expiresAt || new Date(lease.expiresAt).getTime() <= new Date(now).getTime(); }
function validateManifestMarkers(manifest, markers = {}) { return manifest.targetManifest.every((row) => markers[row.markerId] && markers[row.markerId].hash === row.hash && markers[row.markerId].status === "complete"); }
function retryState(error, attempts = 0) { return { state: attempts >= 5 ? OPERATION_STATES.FAILED : OPERATION_STATES.RETRYABLE, failure: { message: String(error?.message || error), attempts } }; }

module.exports = { MAX_WRITES, OPERATION_STATES, stable, digest, deterministicOperationId, deterministicActivityId, deterministicMarkerId, chunkTargets, operationManifest, operationChunk, leaseFor, leaseAvailable, validateManifestMarkers, retryState };
