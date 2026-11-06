const crypto = require("node:crypto");
const {
  deterministicOperationId,
  deterministicActivityId,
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
  anchorActivitySnapshot,
  transitionActivity,
} = require("./adapter-core");

const ANCHOR_RECALC_LEASE_OWNER = `anchor-recalc-${crypto.randomUUID()}`;
const ANCHOR_RECALC_LEASE_MS = 60000;
const ANCHOR_RECALC_TYPE = "member-anchor-recalc-v2";
const ANCHOR_RECALC_PAGE_SIZE = 100;

const ANCHOR_RECALC_UNSEALED_RETENTION_DAYS = 7;
const ANCHOR_RECALC_SEALED_RETENTION_DAYS = 30;
const anchorHooks = require("./anchor-hooks");

function setAnchorRecalculationHooks(hooks = {}) {
  anchorHooks.set(hooks);
}

function anchorRecalcPermanentError(error) {
  return ["operation_identity_mismatch", "marker_mismatch", "invalid_existing_civil_date"].includes(error?.message);
}

async function recordAnchorRecalcFailure(db, operationRef, error, now) {
  await db.runTransaction(async (transaction) => {
    const snap = await transaction.get(operationRef);
    if (!snap.exists || ["completed", "superseded", "failedPermanent"].includes(snap.data().state)) return;
    const failure = anchorRecalcPermanentError(error)
      ? { state: "failedPermanent", failure: { message: String(error.message), at: now } }
      : retryableOperation(error, snap.data().attempt, now);
    transaction.update(operationRef, { ...failure, lease: null, updated_at: now });
  });
}

async function runAnchorRecalculationPhase(db, operationRef, phase, work, now) {
  try {
    if (anchorHooks.get()[phase]) await anchorHooks.get()[phase]();
    return await work();
  } catch (error) {
    await recordAnchorRecalcFailure(db, operationRef, error, now);
    return { state: anchorRecalcPermanentError(error) ? "failedPermanent" : "retryable" };
  }
}
function anchorRecalcOperationId(databaseId, familyId, memberId, eventId, fingerprint) {
  return deterministicOperationId(ANCHOR_RECALC_TYPE, familyId, memberId, eventId, fingerprint, databaseId);
}

async function recalculateMemberAnchors(databaseId, familyId, memberId, beforeMember, afterMember, eventId = "legacy", now = new Date()) {
  if (isTerminalMember(afterMember) || !anchorChanged(beforeMember, afterMember)) return { state: "ignored" };
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const fingerprint = anchorFingerprint(afterMember);
  const operationId = anchorRecalcOperationId(databaseId, familyId, memberId, eventId, fingerprint);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  await db.runTransaction(async (transaction) => {
    const existing = await transaction.get(operationRef);
    if (existing.exists) return;
    transaction.create(operationRef, {
      operation_id: operationId, type: ANCHOR_RECALC_TYPE, family_id: familyId, member_id: memberId,
      event_id: eventId, anchor_fingerprint: fingerprint, state: "generatingTargets", sealed: false,
      generation_cursor: null, targetCount: 0, cursor: 0, manifestDigest: digest([]),
      next_retry_at: now, lease: null, attempt: 0, created_at: now, updated_at: now,
    });
  });
  return runAnchorRecalculationPhase(db, operationRef, "generation", () => (
    resumeAnchorRecalculation(databaseId, familyId, operationId, now)
  ), now);
}

async function supersedeAnchorRecalculation(transaction, operationRef, member, now) {
  transaction.update(operationRef, {
    state: "superseded", terminal_reason: terminalMemberReason(member) || "anchor_changed",
    lease: null, next_retry_at: null, updated_at: now,
  });
}

async function discoverAnchorRecalculations(db, state, now = new Date()) {
  if (anchorHooks.get().discovery) await anchorHooks.get().discovery({ state });
  const cursorRef = db.collection("systemLifecycleCursors").doc(`${ANCHOR_RECALC_TYPE}-${state}`);
  const cursorSnap = await cursorRef.get();
  const cursor = cursorSnap.data() || {};
  const baseQuery = db.collectionGroup("lifecycleOperations")
    .where("type", "==", ANCHOR_RECALC_TYPE)
    .where("state", "==", state)
    .where("next_retry_at", "<=", now)
    .orderBy("next_retry_at")
    .orderBy("__name__");
  const pageAfter = async (retryAt, documentPath) => {
    if (!retryAt || !documentPath) return baseQuery.limit(5).get();
    const page = await baseQuery
      .startAfter(retryAt, db.doc(documentPath))
      .limit(5)
      .get();
    return page.empty ? baseQuery.limit(5).get() : page;
  };
  const forward = await pageAfter(cursor.next_retry_at, cursor.document_path);
  const forwardAdvance = forward.docs.at(-1);
  let wrapCyclePages = cursor.wrap_cycle_pages || 1;
  let wrapPagesRemaining = cursor.wrap_pages_remaining ?? wrapCyclePages;
  let wrapRetryAt = cursor.wrap_next_retry_at;
  let wrapDocumentPath = cursor.wrap_document_path;
  if (wrapPagesRemaining <= 0) {
    wrapCyclePages *= 2;
    wrapPagesRemaining = wrapCyclePages;
    wrapRetryAt = null;
    wrapDocumentPath = null;
  }
  let wrap;
  if (wrapRetryAt && wrapDocumentPath) {
    wrap = await baseQuery
      .startAfter(wrapRetryAt, db.doc(wrapDocumentPath))
      .limit(5)
      .get();
  } else {
    wrap = await baseQuery.limit(5).get();
  }
  if (wrap.empty) {
    wrap = await baseQuery.limit(5).get();
    wrapCyclePages = 1;
    wrapPagesRemaining = 1;
  }
  wrapPagesRemaining -= 1;
  const rows = [...new Map(
    [...forward.docs, ...wrap.docs].map((row) => [row.ref.path, row])
  ).values()];
  const wrapAdvance = wrap.docs.at(-1);
  if (forwardAdvance || wrapAdvance) {
    await cursorRef.set({
      ...(forwardAdvance ? {
        next_retry_at: forwardAdvance.data().next_retry_at,
        document_path: forwardAdvance.ref.path,
      } : {}),
      ...(wrapAdvance ? {
        wrap_next_retry_at: wrapAdvance.data().next_retry_at,
        wrap_document_path: wrapAdvance.ref.path,
        wrap_cycle_pages: wrapCyclePages,
        wrap_pages_remaining: wrapPagesRemaining,
      } : {}),
      updated_at: now,
    });
  }
  return rows;
}

async function resumeAnchorRecalculation(databaseId, familyId, operationId, now = new Date()) {
  const db = dbFor(databaseId);
  if (!familyId || !operationId) {
    const states = ["generatingTargets", "running", "retryable", "finalizing"];
    const resumed = [];
    const discoveryFailures = [];
    const dueByState = [];
    for (const state of states) {
      try {
        dueByState.push(await discoverAnchorRecalculations(db, state, now));
      } catch (error) {
        const failure = {
          event: "resumer_discovery_index_error",
          state,
          retryable: true,
          code: typeof error?.code === "string" ? error.code : "query_failed",
        };
        console.error(JSON.stringify(failure));
        discoveryFailures.push(failure);
        dueByState.push([]);
      }
    }
    if (discoveryFailures.length) {
      const error = new Error("anchor_recalculation_discovery_failed");
      error.code = "anchor_recalculation_discovery_failed";
      error.retryable = true;
      error.discoveryFailures = discoveryFailures.map(({ state, code }) => ({ state, code }));
      throw error;
    }
    for (const due of dueByState) {
      for (const row of due) {
        const family = row.ref.parent.parent;
        resumed.push(await resumeAnchorRecalculation(databaseId, family.id, row.id, now));
      }
    }
    return { resumed, discoveryFailures };
  }
  const familyRef = db.collection("family").doc(familyId);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  const opSnap = await operationRef.get();
  const operation = opSnap.data();
  if (!operation || ["completed", "superseded", "failedPermanent"].includes(operation.state)) return { operationId, state: operation?.state || "missing" };
  if (operation.state === "retryable") {
    await db.runTransaction(async (transaction) => {
      const current = await transaction.get(operationRef);
      if (current.exists && current.data().state === "retryable") {
        transaction.update(operationRef, { state: current.data().sealed ? "running" : "generatingTargets", next_retry_at: now, updated_at: now });
      }
    });
    return resumeAnchorRecalculation(databaseId, familyId, operationId, now);
  }
  if (operation.state === "generatingTargets") {
    const memberRef = familyRef.collection("members").doc(operation.member_id);
    const memberSnap = await memberRef.get();
    const member = memberSnap.exists ? memberSnap.data() : null;
    if (!member || isTerminalMember(member) || anchorFingerprint(member) !== operation.anchor_fingerprint) {
      await db.runTransaction((transaction) => supersedeAnchorRecalculation(transaction, operationRef, member, now));
      return { operationId, state: "superseded" };
    }
    await db.runTransaction(async (transaction) => {
      const [currentOpSnap, currentMemberSnap] = await Promise.all([transaction.get(operationRef), transaction.get(memberRef)]);
      const currentOp = currentOpSnap.data();
      const currentMember = currentMemberSnap.exists ? currentMemberSnap.data() : null;
      if (!currentOp || currentOp.state !== "generatingTargets") return;
      if ((currentOp.generation_cursor || null) !== (operation.generation_cursor || null)) return;
      if (!currentMember || isTerminalMember(currentMember) || anchorFingerprint(currentMember) !== currentOp.anchor_fingerprint) {
        await supersedeAnchorRecalculation(transaction, operationRef, currentMember, now);
        return;
      }
      let query = familyRef.collection("todos").orderBy("__name__").limit(ANCHOR_RECALC_PAGE_SIZE);
      if (currentOp.generation_cursor) query = query.startAfter(currentOp.generation_cursor);
      const page = await transaction.get(query);
      if (anchorHooks.get().generationPage) {
        await anchorHooks.get().generationPage({
          cursor: currentOp.generation_cursor || null,
          pageSize: page.size,
        });
      }
      if (page.empty) {
        transaction.update(operationRef, { state: "running", sealed: true, sealed_at: now, cursor: 0, next_retry_at: now, updated_at: now });
        return;
      }
      const targetManifestRef = familyRef.collection("lifecycleOperationTargets").doc(operationId);
      const itemsRef = targetManifestRef.collection("items");
      let count = Number(currentOp.targetCount || 0);
      let rolling = currentOp.manifestDigest || digest([]);
      transaction.set(targetManifestRef, {
        operation_id: operationId,
        updated_at: now,
      }, { merge: true });
      for (const todo of page.docs.map(dataWithId).filter((row) => row.anchor_ref
        && (row.anchor_ref.owner_member_id || row.anchor_ref.member_id) === currentOp.member_id)) {
        const item = { operation_id: operationId, ordinal: count, targetId: todo.id, hash: digest(todo) };
        transaction.set(itemsRef.doc(targetOrdinal(count)), item);
        rolling = digest([rolling, item.targetId, item.hash]);
        count += 1;
      }
      transaction.update(operationRef, {
        generation_cursor: page.docs.at(-1).id, targetCount: count, manifestDigest: rolling,
        next_retry_at: now, updated_at: now,
      });
    });
    return { operationId, state: "generatingTargets" };
  }
  if (operation.state === "running") {
    await runAnchorRecalculationPhase(db, operationRef, "effect", () => (
      applyAnchorRecalculationChunk(databaseId, familyId, operationId, now)
    ), now);
  }
  const latest = (await operationRef.get()).data();
  if (latest?.state === "finalizing") {
    await runAnchorRecalculationPhase(db, operationRef, "finalizer", () => (
      finalizeAnchorRecalculation(databaseId, familyId, operationId, now)
    ), now);
  }
  return { operationId, state: (await operationRef.get()).data()?.state };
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
        ? planMemberAnchorRecalculation({ todos: [todo] }, op.member_id, {}, member, now)[0] : null;
      const changedFields = update && Object.entries(update.fields)
        .some(([key, value]) => key !== "updated_at" && key !== "updated_by" && JSON.stringify(todo[key]) !== JSON.stringify(value));
      if (update && changedFields) { transaction.update(todoRefs[index], update.fields); changed += 1; } else if (update) noop += 1; else skipped += 1;
      transaction.create(markerRefs[index], {
        operation_id: operationId,
        target_id: item.targetId,
        status: update ? (changedFields ? "complete" : "noop") : "skipped",
        before_snapshot: anchorActivitySnapshot(todo),
        after_snapshot: anchorActivitySnapshot(update && changedFields ? { ...todo, ...update.fields } : todo),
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
async function purgeExpiredAnchorRecalculations(databaseId, now = new Date(), limit = 25) {
  const db = dbFor(databaseId);
  const terminalStates = ["completed", "superseded", "failedPermanent"];
  const unsealedCutoff = new Date(now.getTime() - ANCHOR_RECALC_UNSEALED_RETENTION_DAYS * 86400000);
  const sealedCutoff = new Date(now.getTime() - ANCHOR_RECALC_SEALED_RETENTION_DAYS * 86400000);
  const unsealedLimit = Math.ceil(limit / 2);
  const sealedLimit = Math.floor(limit / 2);
  const [unsealed, sealed] = await Promise.all([
    db.collectionGroup("lifecycleOperations")
      .where("type", "==", ANCHOR_RECALC_TYPE)
      .where("state", "in", terminalStates)
      .where("sealed", "==", false)
      .where("updated_at", "<", unsealedCutoff)
      .orderBy("updated_at")
      .limit(unsealedLimit)
      .get(),
    db.collectionGroup("lifecycleOperations")
      .where("type", "==", ANCHOR_RECALC_TYPE)
      .where("state", "in", terminalStates)
      .where("sealed", "==", true)
      .where("updated_at", "<", sealedCutoff)
      .orderBy("updated_at")
      .limit(sealedLimit)
      .get(),
  ]);
  const terminal = { docs: [...unsealed.docs, ...sealed.docs] };
  const childDeleteLimit = Math.floor((MAX_WRITES - 2) / 2);
  let deleted = 0;
  for (const opSnap of terminal.docs) {
    const familyRef = opSnap.ref.parent.parent;
    const operationId = opSnap.id;
    const targetManifestRef = familyRef.collection("lifecycleOperationTargets").doc(operationId);
    const [items, markers] = await Promise.all([
      targetManifestRef.collection("items").limit(childDeleteLimit).get(),
      familyRef.collection("lifecycleMarkers")
        .where("operation_id", "==", operationId).limit(childDeleteLimit).get(),
    ]);
    const batch = db.batch();
    for (const row of items.docs) batch.delete(row.ref);
    for (const row of markers.docs) batch.delete(row.ref);
    const childrenExhausted = items.size < childDeleteLimit && markers.size < childDeleteLimit;
    if (childrenExhausted) {
      batch.delete(targetManifestRef);
      batch.delete(opSnap.ref);
    }
    await batch.commit();
    if (childrenExhausted) deleted += 1;
  }
  return { deleted };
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
    const changedMarkerSnap = await transaction.get(
      familyRef.collection("lifecycleMarkers")
        .where("operation_id", "==", operationId)
        .where("status", "==", "complete")
        .limit(20)
    );
    const changedMarkers = changedMarkerSnap.docs
      .map((row) => row.data())
      .map((marker) => ({
        ...marker,
        before_snapshot: marker.before_snapshot?.subject_member_id === op.member_id
          ? { ...marker.before_snapshot, subject_name: member.name || null }
          : marker.before_snapshot,
        after_snapshot: marker.after_snapshot?.subject_member_id === op.member_id
          ? { ...marker.after_snapshot, subject_name: member.name || null }
          : marker.after_snapshot,
      }));
    const activityRef = familyRef.collection("activities").doc(
      deterministicActivityId(operationId, "summary")
    );
    if (anchorHooks.get().finalizerCommit) {
      await anchorHooks.get().finalizerCommit({ targetCount: Number(op.targetCount || 0) });
    }
    if (!(await transaction.get(activityRef)).exists) {
      const preview = changedMarkers.slice(0, 20);
      transaction.create(activityRef, transitionActivity({
        action: ".memberAnchorRecalculated",
        familyId,
        targetTodoIds: changedMarkers.slice(0, 100).map((marker) => marker.target_id),
        before: preview.map((marker) => marker.before_snapshot).filter(Boolean),
        after: preview.map((marker) => marker.after_snapshot).filter(Boolean),
        now,
        operationId,
        extra: {
          summary: {
            target_count: op.targetCount,
            ...(op.counters || {}),
            preview_count: preview.length,
            target_ids_truncated: Number(op.counters?.changed || 0) > changedMarkers.length,
          },
        },
      }));
    }
    transaction.update(operationRef, { state: "completed", completed_at: now, next_retry_at: null, lease: null, updated_at: now });
    return { state: "completed" };
  });
}

module.exports = {
  setAnchorRecalculationHooks,
  anchorRecalcPermanentError,
  runAnchorRecalculationPhase,
  anchorRecalcOperationId,
  recalculateMemberAnchors,
  supersedeAnchorRecalculation,
  discoverAnchorRecalculations,
  resumeAnchorRecalculation,
  applyAnchorRecalculationChunk,
  purgeExpiredAnchorRecalculations,
  finalizeAnchorRecalculation,
  recordAnchorRecalcFailure,
};
