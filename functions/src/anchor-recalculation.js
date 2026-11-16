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
  anchorFingerprint,
  memberAnchorRecalculationGate,
  recalculatedSubscriptionAnchor,
} = require("./lifecycle");
const {
  dbFor,
  dataWithId,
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

const {
  supersedeAnchorRecalculation,
  applyAnchorRecalculationChunk,
  finalizeAnchorRecalculation,
} = require("./anchor-recalculation-writes");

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
  if (isTerminalMember(afterMember)) return { state: "ignored" };
  const gate = memberAnchorRecalculationGate(beforeMember, afterMember);
  if (gate.state !== "run") {
    if (gate.reason) console.warn(JSON.stringify({ event: "anchor_recalculation_not_run", databaseId, familyId, memberId, ...gate }));
    return gate;
  }
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const fingerprint = anchorFingerprint(afterMember);
  const operationId = anchorRecalcOperationId(databaseId, familyId, memberId, eventId, fingerprint);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  await db.runTransaction(async (transaction) => {
    const existing = await transaction.get(operationRef);
    if (existing.exists) return;
    const subscriptions = await transaction.get(familyRef.collection("guideSubscriptions")
      .where("subject_member_id", "==", memberId));
    transaction.create(operationRef, {
      operation_id: operationId, type: ANCHOR_RECALC_TYPE, family_id: familyId, member_id: memberId,
      event_id: eventId, anchor_fingerprint: fingerprint, state: "generatingTargets", sealed: false,
      generation_cursor: null, targetCount: 0, cursor: 0, manifestDigest: digest([]),
      next_retry_at: now, lease: null, attempt: 0, created_at: now, updated_at: now,
    });
    for (const subscription of subscriptions.docs) {
      const anchor = recalculatedSubscriptionAnchor(subscription.data(), beforeMember, afterMember);
      if (anchor) transaction.update(subscription.ref, { anchor, updated_at: now });
    }
  });
  return runAnchorRecalculationPhase(db, operationRef, "generation", () => (
    resumeAnchorRecalculation(databaseId, familyId, operationId, now)
  ), now);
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

// The Firestore admin SDK rejects with a numeric gRPC status (FAILED_PRECONDITION is 9),
// so a string-only read of error.code degraded every cause to "query_failed".
const DISCOVERY_GRPC_CODES = {
  3: "invalid-argument",
  4: "deadline-exceeded",
  5: "not-found",
  7: "permission-denied",
  8: "resource-exhausted",
  9: "failed-precondition",
  13: "internal",
  14: "unavailable",
};

function discoveryFailure(databaseId, state, error) {
  const message = String(error?.message || "");
  const missingIndex = /requires .*index/i.test(message);
  const code = typeof error?.code === "string"
    ? error.code
    : DISCOVERY_GRPC_CODES[error?.code] || `code_${error?.code ?? "unknown"}`;
  return {
    event: "resumer_discovery_index_error",
    databaseId,
    state,
    retryable: !missingIndex,
    reason: missingIndex ? "missing_index" : "query_failed",
    code,
    message,
  };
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
        const failure = discoveryFailure(databaseId, state, error);
        console.error(JSON.stringify(failure));
        discoveryFailures.push(failure);
        dueByState.push([]);
      }
    }
    if (discoveryFailures.length) {
      const error = new Error("anchor_recalculation_discovery_failed");
      error.code = "anchor_recalculation_discovery_failed";
      error.retryable = discoveryFailures.some((failure) => failure.retryable);
      error.discoveryFailures = discoveryFailures.map(({ databaseId, state, code, reason }) => (
        { databaseId, state, code, reason }
      ));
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
