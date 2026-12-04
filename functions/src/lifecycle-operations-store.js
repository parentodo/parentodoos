const { FieldValue } = require("firebase-admin/firestore");
const {
  deterministicOperationId,
  operationManifest,
  MAX_WRITES,
  leaseAvailable,
  targetRows,
  targetOrdinal,
} = require("./lifecycle-operations");
const { dbFor } = require("./adapter-core");
const deletionHooks = require("./deletion-hooks");

// Each target list gets its own row set. The archive cascade's operation id names the Member and the epoch, not
// the list, so two creators of one id would otherwise overwrite each other's rows. Operations created before this
// (and anchor recalculations, which write their own rows) have no target_rows_id and keep rows under the id.
function targetItems(familyRef, operationId, targetRowsId = null) {
  return familyRef.collection("lifecycleOperationTargets").doc(targetRowsId || operationId).collection("items");
}

async function createLifecycleOperation(databaseId, familyId, type, targetIds, targetHashes = {}, now = new Date(), identity = {}) {
  const db = dbFor(databaseId);
  const operationId = deterministicOperationId(type, familyId, identity.subject || targetIds, identity.guideVersion || null, identity.publicationHash || null, identity.payloadHash || null);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("lifecycleOperations").doc(operationId);
  const manifest = operationManifest({ operationId, type, targets: targetIds, targetHashes, createdAt: now, revision: identity.revision || null, payloadHash: identity.payloadHash || null });
  const existingSnap = await ref.get();
  if (existingSnap.exists) {
    const existing = existingSnap.data() || {};
    if (existing.targetCount !== manifest.targetCount || existing.manifestDigest !== manifest.manifestDigest || existing.payloadHash !== manifest.payloadHash) throw new Error("operation_identity_mismatch");
  }
  await deletionHooks.afterStep("lifecycleOperationChecked", { operationId, targetCount: manifest.targetCount });
  const rows = targetRows({ operationId, targets: targetIds, targetHashes });
  const targetRowsId = `${operationId}-${manifest.manifestDigest}`;
  const items = targetItems(familyRef, operationId, targetRowsId);
  for (let offset = 0; offset < rows.length; offset += MAX_WRITES) {
    const batch = db.batch();
    rows.slice(offset, offset + MAX_WRITES).forEach((row) => batch.set(items.doc(targetOrdinal(row.ordinal)), row));
    await batch.commit();
  }
  await deletionHooks.afterStep("lifecycleTargetsWritten", { operationId, targetCount: manifest.targetCount });
  await db.runTransaction(async (transaction) => {
    const snap = await transaction.get(ref);
    if (snap.exists) {
      const existing = snap.data() || {};
      if (existing.targetCount !== manifest.targetCount || existing.manifestDigest !== manifest.manifestDigest || existing.payloadHash !== manifest.payloadHash) throw new Error("operation_identity_mismatch");
      return;
    }
    transaction.create(ref, { ...manifest, state: "prepared", target_rows_id: targetRowsId });
  });
  return { operationId, manifest: { ...manifest, state: "prepared" } };
}
async function claimLifecycleOperationChunk(
  databaseId,
  familyId,
  operationId,
  owner,
  targetEffect,
  now = new Date(),
) {
  const db = dbFor(databaseId); const familyRef = db.collection("family").doc(familyId); const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(opRef); if (!opSnap.exists) throw new Error("operation_not_found");
    const operation = opSnap.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent" || operation.state === "superseded") return { state: operation.state, cursor: operation.cursor || 0, writes: 0 };
    if (operation.lease && operation.lease.owner !== owner && !leaseAvailable(operation.lease, now)) throw new Error("operation_leased");
    const cursor = Number(operation.cursor || 0);
    const capacity = Math.floor((MAX_WRITES - 2) / 3);
    const requested = Math.max(0, Math.min(capacity, Number(operation.targetCount || 0) - cursor));
    const items = targetItems(familyRef, operationId, operation.target_rows_id);
    const targetSnap = requested ? await transaction.get(items.orderBy("__name__").startAt(targetOrdinal(cursor)).limit(requested)) : { docs: [] };
    const targets = targetSnap.docs.map((doc) => doc.data());
    // N2: a purge between createLifecycleOperation's target write and its operation create leaves an operation
    // whose targets are gone. Without this, every chunk reads none, keeps the cursor and the drivers never stop.
    if (targets.length < requested) {
      transaction.update(opRef, { state: "failedPermanent", failure: { reason: "targets_missing", cursor, found: targets.length }, lease: null });
      return { state: "failedPermanent", reason: "targets_missing", cursor, writes: 1 };
    }
    const markerRefs = targets.map((target) => familyRef.collection("lifecycleMarkers").doc(target.markerId));
    const markerSnaps = markerRefs.length ? await transaction.getAll(...markerRefs) : [];
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index]; const marker = markerSnaps[index];
      if (marker.exists && marker.data()?.status === "complete" && marker.data()?.hash !== (target.hash || null)) {
        transaction.update(opRef, { state: "failedPermanent", failure: { reason: "marker_mismatch", targetId: target.targetId }, lease: null, updatedAt: now });
        return { state: "failedPermanent", reason: "marker_mismatch", cursor, writes: 1 };
      }
    }
    const stagedWrites = [];
    const stagedTransaction = {
      get: (...args) => transaction.get(...args),
      getAll: (...args) => transaction.getAll(...args),
      create: (...args) => stagedWrites.push({ method: "create", args }),
      set: (...args) => stagedWrites.push({ method: "set", args }),
      update: (...args) => stagedWrites.push({ method: "update", args }),
      delete: (...args) => stagedWrites.push({ method: "delete", args }),
    };
    let writes = 1; let effects = 0; let markers = 0; let skipped = 0;
    const effectWritesByTarget = await Promise.all(targets.map(async (target, index) => {
      const marker = markerSnaps[index];
      if (marker.exists && marker.data()?.status === "complete") return null;
      return Number((await targetEffect(stagedTransaction, target, familyRef)) ?? 1);
    }));
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index]; const markerRef = markerRefs[index];
      const effectWrites = effectWritesByTarget[index];
      if (effectWrites == null) { skipped += 1; continue; }
      stagedWrites.push({ method: "create", args: [markerRef, { operation_id: operationId, target_id: target.targetId, hash: target.hash || null, status: "complete", completed_at: now, effect_writes: effectWrites }] });
      effects += effectWrites; markers += 1; writes += effectWrites + 1;
    }
    for (const write of stagedWrites) transaction[write.method](...write.args);
    const nextCursor = cursor + targets.length;
    const state = nextCursor >= Number(operation.targetCount || 0) ? "finalizing" : "running";
    transaction.update(opRef, { state, cursor: nextCursor, completed_count: nextCursor, target_count: operation.targetCount, lease: null, attempt: Number(operation.attempt || 0), updatedAt: now, failure: null, counters: { ...(operation.counters || {}), completed: nextCursor, skipped: Number(operation.counters?.skipped || 0) + skipped, effects: Number(operation.counters?.effects || 0) + effects, markers: Number(operation.counters?.markers || 0) + markers, writes: Number(operation.counters?.writes || 1) + writes } });
    return { state, cursor: nextCursor, completedCount: nextCursor, writes };
  });
}
async function retryLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  const opRef = db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(opRef);
    if (!snapshot.exists) throw new Error("operation_not_found");
    const operation = snapshot.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent") {
      return { operationId, state: operation.state, attempt: Number(operation.attempt || 0) };
    }
    const attempt = Number(operation.attempt || 0) + 1;
    const failure = { message: String(error?.message || error), attempt, at: now };
    const state = attempt >= 5 ? "failedPermanent" : "running";
    transaction.update(opRef, { state, attempt, failure, lease: null, updatedAt: now });
    return { operationId, state, attempt };
  });
}
async function finalizeLifecycleOperation(databaseId, familyId, operationId, finalizer, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  let result;
  do {
    result = await db.runTransaction(async (transaction) => {
      const opSnap = await transaction.get(opRef);
      if (!opSnap.exists) throw new Error("operation_not_found");
      const operation = opSnap.data();
      if (operation.state === "completed") return { operationId, state: "completed", completedCount: operation.targetCount };
      if (operation.state !== "finalizing" || Number(operation.cursor || 0) !== Number(operation.targetCount || 0)) {
        throw new Error("operation_not_finalizable");
      }
      if (!operation.manifestDigest || operation.counters?.manifestDigest !== operation.manifestDigest
        || Number(operation.counters?.completed || 0) !== Number(operation.targetCount || 0)) {
        throw new Error("operation_counters_unverified");
      }
      const continuation = await finalizer(transaction, familyRef, operation);
      if (continuation && continuation.done === false) {
        transaction.update(opRef, { state: "finalizing", finalize_cursor: continuation.nextCursor, lease: null, updatedAt: now });
        return { operationId, state: "finalizing", cursor: continuation.nextCursor };
      }
      transaction.update(opRef, { state: "completed", lease: null, finalizedAt: now, updatedAt: now });
      return { operationId, state: "completed", completedCount: operation.targetCount };
    });
  } while (result.state === "finalizing");
  return result;
}
async function permanentlyFailLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  await db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId).set({ state: "failedPermanent", lease: null, failure: { message: String(error?.message || error), permanent: true, at: now }, updatedAt: now }, { merge: true });
  return { operationId, state: "failedPermanent" };
}
function serverTimestamp() {
  return FieldValue.serverTimestamp();
}

module.exports = {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  retryLifecycleOperation,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  serverTimestamp,
};
