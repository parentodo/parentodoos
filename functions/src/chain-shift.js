const { planChainShiftCommit, selectShiftScope, scopedRevisions, sortChainCandidates, validateChainIntent, validateShiftMode, anchorConflictTodoIds } = require("./lifecycle-shift");
const { guideAnchorDatesForTodos, todoAnchorOwner } = require("./lifecycle-dates");
const { shiftCivilToday } = require("./client-civil-today");
const {
  dbFor,
  dataWithId,
  normalizeDate,
  callableTodoSnapshot,
} = require("./adapter-core");

async function validateChainShiftActor(databaseId, familyId, actorMemberId, uid) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const [familySnap, actorSnap] = await Promise.all([
    familyRef.get(),
    familyRef.collection("members").doc(actorMemberId).get(),
  ]);
  if (!familySnap.exists) return { ok: false, reason: "family_not_found" };
  const family = familySnap.data() || {};
  if (!Array.isArray(family.user_ids) || !family.user_ids.includes(uid)) {
    return { ok: false, reason: "not_family_member" };
  }
  if (family.deleted_at != null) return { ok: false, reason: "family_deleted" };
  if (Array.isArray(family.archived_parent_user_ids) && family.archived_parent_user_ids.includes(uid)) {
    return { ok: false, reason: "archived_parent" };
  }
  if (!Array.isArray(family.active_parent_user_ids) || !family.active_parent_user_ids.includes(uid)) {
    return { ok: false, reason: "not_active_parent" };
  }
  if (!actorSnap.exists) return { ok: false, reason: "actor_member_not_found" };
  const actor = actorSnap.data() || {};
  if (actor.role !== "parent" || actor.user_id !== uid || actor.archived_at != null || actor.deleted_at != null) {
    return { ok: false, reason: "actor_member_mismatch" };
  }
  return { ok: true };
}

function requireOperationId(operationId) {
  if (typeof operationId !== "string" || operationId.length < 1 || operationId.length > 128
    || !/^[A-Za-z0-9._:-]+$/.test(operationId)) {
    throw new Error("invalid_operation_id");
  }
  return operationId;
}

function chainShiftRequestFields(targetTodoId, chainIntent, revisions, mode = "chain") {
  if (typeof targetTodoId !== "string" || !targetTodoId || targetTodoId.includes("/")) {
    throw new Error("target_todo_required");
  }
  validateChainIntent(chainIntent);
  validateShiftMode(mode);
  // SR-065 (Q-05): a pinned Todo is not moved together with the Todos after it.
  if (mode === "chain" && chainIntent.kind === "pinned") throw new Error("invalid_chain_intent");
  const intentKeys = chainIntent.kind === "pinned" ? ["kind", "window_start", "window_end"] : ["kind", "offset"];
  if (Object.keys(chainIntent).some((key) => !intentKeys.includes(key))
    || (chainIntent.kind === "relativeOffset" && (Array.isArray(chainIntent.offset)
      || [["weekOfYear", "week_of_year"], ["weekOfMonth", "week_of_month"]].some(([camel, snake]) =>
        chainIntent.offset[camel] !== undefined && chainIntent.offset[snake] !== undefined
        && chainIntent.offset[camel] !== chainIntent.offset[snake])))) {
    throw new Error("invalid_chain_intent");
  }
  const intent = chainIntent.kind === "pinned"
    ? { kind: "pinned", window_start: chainIntent.window_start, window_end: chainIntent.window_end }
    : { kind: "relativeOffset", offset: {
      year: chainIntent.offset.year ?? 0,
      month: chainIntent.offset.month ?? 0,
      week_of_year: chainIntent.offset.weekOfYear ?? chainIntent.offset.week_of_year ?? 0,
      week_of_month: chainIntent.offset.weekOfMonth ?? chainIntent.offset.week_of_month ?? 0,
      day: chainIntent.offset.day ?? 0,
    } };
  if (!revisions || typeof revisions !== "object" || Array.isArray(revisions)) {
    throw new Error("expected_updated_at_by_todo_id_required");
  }
  const ids = Object.keys(revisions).sort();
  if (!ids.includes(targetTodoId) || ids.some((id) => !id || id.includes("/"))) {
    throw new Error("incomplete_chain_scope");
  }
  const expected = Object.fromEntries(ids.map((id) => {
    const date = normalizeDate(revisions[id]);
    if (!date) throw new Error("expected_updated_at_by_todo_id_required");
    return [id, date.toISOString()];
  }));
  return {
    target_todo_id: targetTodoId,
    chain_intent: intent,
    expected_updated_at_by_todo_id: expected,
    mode,
  };
}

function assertChainShiftRegistration(operation, uid, memberId, fields) {
  const payload = operation.payload || {};
  if (operation.schema_version !== 1 || operation.type !== "scheduleShift"
    || operation.actor_uid !== uid || operation.actor_member_id !== memberId
    || payload.actor_member_id !== memberId || fields.chain_intent.kind !== "relativeOffset"
    || (payload.mode || "chain") !== fields.mode) {
    throw new Error("operation_request_mismatch");
  }
  let registered;
  try {
    registered = chainShiftRequestFields(payload.target_todo_id,
      { kind: "relativeOffset", offset: payload.offset }, payload.expected_updated_at_by_todo_id,
      payload.mode || "chain");
  } catch {
    throw new Error("operation_request_mismatch");
  }
  if (JSON.stringify(registered) !== JSON.stringify(fields)
    || !Array.isArray(payload.affected_todo_ids)
    || JSON.stringify([...payload.affected_todo_ids].sort()) !== JSON.stringify(Object.keys(fields.expected_updated_at_by_todo_id).sort())) {
    throw new Error("operation_request_mismatch");
  }
}

async function commitChainShift(
  databaseId,
  uid,
  targetTodoId,
  chainIntent,
  expectedUpdatedAtByTodoId,
  operationId,
  mode = "chain",
  now = new Date(),
  timeZone = undefined,
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  return db.runTransaction(async (transaction) => {
    const userRef = db.collection("users").doc(uid);
    const userSnap = await transaction.get(userRef);
    if (!userSnap.exists || !userSnap.data()?.family_id) throw new Error("not_family_member");
    const familyId = userSnap.data().family_id;
    const scopedFamilyRef = db.collection("family").doc(familyId);
    const memberId = userSnap.data().member_id;
    const [familySnap, actorSnap] = await Promise.all([
      transaction.get(scopedFamilyRef),
      transaction.get(scopedFamilyRef.collection("members").doc(memberId)),
    ]);
    if (!familySnap.exists || familySnap.data()?.deleted_at != null) throw new Error("family_not_found");
    const family = familySnap.data() || {};
    if (!family.active_parent_user_ids?.includes(uid)
      || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
    if (!actorSnap.exists || actorSnap.data()?.role !== "parent" || actorSnap.data()?.user_id !== uid
      || actorSnap.data()?.archived_at != null || actorSnap.data()?.deleted_at != null) {
      throw new Error("actor_member_mismatch");
    }

    const requestFields = chainShiftRequestFields(targetTodoId, chainIntent, expectedUpdatedAtByTodoId, mode);
    const today = shiftCivilToday(timeZone, now);

    const operationSnap = await transaction.get(scopedFamilyRef.collection("operations").doc(operationId));
    if (operationSnap.exists) {
      assertChainShiftRegistration(operationSnap.data(), uid, memberId, requestFields);
      // D7 r1: a rejected op is final. The read is in this transaction, so a rejection committed after it aborts this
      // commit (the transaction retries and then refuses). An acknowledged op has no recorded outcome to replay (no
      // receipts until QA), so it is evaluated again, never refused here.
      if (operationSnap.data().state === "rejected") throw new Error("operation_terminal");
    }

    const targetRef = scopedFamilyRef.collection("todos").doc(targetTodoId);
    const targetSnapshot = await transaction.get(targetRef);
    if (!targetSnapshot.exists) throw new Error("todo_not_found");
    const target = dataWithId(targetSnapshot);
    if (target.status !== "pending") throw new Error("target_not_pending");
    let candidates;
    if (!target.subscription_id) {
      if (target.guide_id) throw new Error("target_not_in_scope");
      candidates = [target];
    } else {
      const scopeSnapshot = await transaction.get(scopedFamilyRef.collection("todos")
        .where("subscription_id", "==", target.subscription_id));
      candidates = sortChainCandidates(scopeSnapshot.docs.map(dataWithId).filter((todo) => todo.status === "pending"
        && todo.subject_member_id === target.subject_member_id));
    }
    const scope = selectShiftScope({
      candidates,
      targetTodoId,
      requestedIds: Object.keys(requestFields.expected_updated_at_by_todo_id),
      mode,
    });
    if (!scope.ok) throw new Error(scope.reason);
    let anchorDates = {};
    const anchorTodos = scope.beforeTodos.filter((todo) => todo.schedule_rule && todo.anchor_ref && todoAnchorOwner(todo));
    if (anchorTodos.length) {
      const memberIds = [...new Set(anchorTodos.map(todoAnchorOwner))];
      const subscriptionIds = [...new Set(anchorTodos.map((todo) => todo.subscription_id).filter(Boolean))];
      const snaps = await transaction.getAll(
        ...memberIds.map((id) => scopedFamilyRef.collection("members").doc(id)),
        ...subscriptionIds.map((id) => scopedFamilyRef.collection("guideSubscriptions").doc(id)),
      );
      const dataAt = (index) => (snaps[index].exists ? snaps[index].data() : null);
      const subscriptionsById = new Map(subscriptionIds.map((id, index) => [id, dataAt(memberIds.length + index)]));
      if (anchorConflictTodoIds(anchorTodos, subscriptionsById).length) throw new Error("guide_anchor_conflict");
      anchorDates = guideAnchorDatesForTodos({
        todos: anchorTodos,
        membersById: new Map(memberIds.map((id, index) => [id, dataAt(index)])),
        subscriptionsById,
      });
    }
    const result = planChainShiftCommit({
      beforeTodos: scope.beforeTodos,
      predecessorTodo: scope.predecessorTodo,
      targetTodoId,
      chainIntent,
      expectedUpdatedAtByTodoId: scopedRevisions(
        scope.beforeTodos, requestFields.expected_updated_at_by_todo_id
      ),
      actorMemberId: memberId,
      mode,
      anchorDates,
      now,
      today,
    });
    if (!result.ok) {
      return result;
    }
    const updatedTodos = result.todoUpdates.map((update) => ({ ...update.before, ...update.fields }));
    for (const update of result.todoUpdates) {
      transaction.update(scopedFamilyRef.collection("todos").doc(update.id), update.fields);
    }
    return {
      ok: true,
      updatedTodoIds: result.todoUpdates.map((update) => update.id).sort(),
      updatedTodos: updatedTodos.map(callableTodoSnapshot),
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
    };
  });
}

module.exports = {
  validateChainShiftActor,
  requireOperationId,
  chainShiftRequestFields,
  assertChainShiftRegistration,
  commitChainShift,
};
