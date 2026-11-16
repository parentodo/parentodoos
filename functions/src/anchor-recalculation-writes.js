const crypto = require("node:crypto");
const {
  deterministicOperationId,
  deterministicMarkerId,
  digest,
  leaseFor,
  canClaimLease,
  retryableOperation,
  targetOrdinal,
  MAX_WRITES,
} = require("./lifecycle-operations");
const {
  planMemberAnchorRecalculation,
  isTerminalMember,
  terminalMemberReason,
  anchorChanged,
  anchorFingerprint,
} = require("./lifecycle");
const {
  dbFor,
  dataWithId,
  anchorTodoSnapshot,
} = require("./adapter-core");
const anchorHooks = require("./anchor-hooks");

const {
  ANCHOR_RECALC_LEASE_OWNER,
  ANCHOR_RECALC_LEASE_MS,
  ANCHOR_RECALC_TYPE,
  ANCHOR_RECALC_PAGE_SIZE,
  ANCHOR_RECALC_UNSEALED_RETENTION_DAYS,
  ANCHOR_RECALC_SEALED_RETENTION_DAYS,
} = require("./anchor-recalc-config");

async function supersedeAnchorRecalculation(transaction, operationRef, member, now) {
  transaction.update(operationRef, {
    state: "superseded", terminal_reason: terminalMemberReason(member) || "anchor_changed",
    lease: null, next_retry_at: null, updated_at: now,
  });
}

async function applyAnchorRecalculationChunk(databaseId, familyId, operationId, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(operationRef);
    const op = opSnap.data();
    if (!op || op.state !== "running" || !op.sealed) return { state: op?.state || "missing" };
    if (!canClaimLease(op, ANCHOR_RECALC_LEASE_OWNER, now)) return { state: op.state, leased: true };
    const memberSnap = await transaction.get(familyRef.collection("members").doc(op.member_id));
    const member = memberSnap.exists ? memberSnap.data() : null;
    if (!member || isTerminalMember(member) || anchorFingerprint(member) !== op.anchor_fingerprint) {
      await supersedeAnchorRecalculation(transaction, operationRef, member, now);
      return { state: "superseded" };
    }
    const items = await transaction.get(familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items")
      .orderBy("__name__").startAt(targetOrdinal(Number(op.cursor || 0))).limit(ANCHOR_RECALC_PAGE_SIZE));
    if (items.empty) {
      transaction.update(operationRef, { state: "finalizing", next_retry_at: now, updated_at: now });
      return { state: "finalizing" };
    }
    const targetItems = items.docs.map((itemDoc) => itemDoc.data());
    const markerRefs = targetItems.map((item) => familyRef.collection("lifecycleMarkers").doc(deterministicMarkerId(operationId, item.targetId)));
    const todoRefs = targetItems.map((item) => familyRef.collection("todos").doc(item.targetId));
    const [markerSnaps, todoSnaps] = await Promise.all([
      transaction.getAll(...markerRefs),
      transaction.getAll(...todoRefs),
    ]);
    const subscriptionIds = [...new Set(todoSnaps
      .map((snap) => (snap.exists ? snap.data().subscription_id : null))
      .filter(Boolean))];
    const subscriptionSnaps = subscriptionIds.length
      ? await transaction.getAll(...subscriptionIds.map((id) => familyRef.collection("guideSubscriptions").doc(id)))
      : [];
    const subscriptions = subscriptionSnaps.filter((snap) => snap.exists).map(dataWithId);
    transaction.update(operationRef, {
      lease: leaseFor(operationId, ANCHOR_RECALC_LEASE_OWNER, now, ANCHOR_RECALC_LEASE_MS),
    });
    let changed = 0; let noop = 0; let skipped = 0;
    for (let index = 0; index < targetItems.length; index += 1) {
      const item = targetItems[index];
      if (markerSnaps[index].exists) continue;
      const todoSnap = todoSnaps[index];
      const todo = todoSnap.exists ? dataWithId(todoSnap) : null;
      const update = todo
        ? planMemberAnchorRecalculation({ todos: [todo], subscriptions }, op.member_id, member, now)[0] : null;
      const changedFields = update && Object.entries(update.fields)
        .some(([key, value]) => key !== "updated_at" && key !== "updated_by" && JSON.stringify(todo[key]) !== JSON.stringify(value));
      if (update && changedFields) { transaction.update(todoRefs[index], update.fields); changed += 1; } else if (update) noop += 1; else skipped += 1;
      transaction.create(markerRefs[index], {
        operation_id: operationId,
        target_id: item.targetId,
        status: update ? (changedFields ? "complete" : "noop") : "skipped",
        before_snapshot: anchorTodoSnapshot(todo),
        after_snapshot: anchorTodoSnapshot(update && changedFields ? { ...todo, ...update.fields } : todo),
        completed_at: now,
      });
    }
    if (anchorHooks.get().effectChunk) {
      await anchorHooks.get().effectChunk({
        cursor: Number(op.cursor || 0),
        itemCount: targetItems.length,
      });
    }
    const cursor = Number(op.cursor || 0) + items.size;
    transaction.update(operationRef, {
      cursor, state: cursor >= Number(op.targetCount || 0) ? "finalizing" : "running",
      counters: { ...(op.counters || {}), changed: Number(op.counters?.changed || 0) + changed, noop: Number(op.counters?.noop || 0) + noop, skipped: Number(op.counters?.skipped || 0) + skipped },
      next_retry_at: now, lease: null, updated_at: now,
    });
    return { state: cursor >= Number(op.targetCount || 0) ? "finalizing" : "running" };
  });
}

async function finalizeAnchorRecalculation(databaseId, familyId, operationId, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(operationRef);
    const op = opSnap.data();
    if (!op || op.state === "completed" || op.state === "superseded") return { state: op?.state || "missing" };
    if (op.state !== "finalizing" || Number(op.cursor || 0) !== Number(op.targetCount || 0)) return { state: op.state };
    const terminalMarkerCount = Number(op.counters?.changed || 0)
      + Number(op.counters?.noop || 0)
      + Number(op.counters?.skipped || 0);
    if (terminalMarkerCount !== Number(op.targetCount || 0)) return { state: "finalizing" };
    const memberSnap = await transaction.get(familyRef.collection("members").doc(op.member_id));
    const member = memberSnap.exists ? memberSnap.data() : null;
    if (!member || isTerminalMember(member) || anchorFingerprint(member) !== op.anchor_fingerprint) {
      await supersedeAnchorRecalculation(transaction, operationRef, member, now);
      return { state: "superseded" };
    }
    if (anchorHooks.get().finalizerCommit) {
      await anchorHooks.get().finalizerCommit({ targetCount: Number(op.targetCount || 0) });
    }
    transaction.update(operationRef, { state: "completed", completed_at: now, next_retry_at: null, lease: null, updated_at: now });
    return { state: "completed" };
  });
}

module.exports = {
  supersedeAnchorRecalculation,
  applyAnchorRecalculationChunk,
  finalizeAnchorRecalculation,
};
