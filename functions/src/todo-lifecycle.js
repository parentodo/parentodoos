const { deterministicActivityId, MAX_WRITES } = require("./lifecycle-operations");
const {
  archiveFields,
  isExpiredArchivedTodo,
  isStrictCivilDate,
} = require("./lifecycle");
const { requireOperationId } = require("./chain-shift");
const {
  dbFor,
  dataWithId,
  assertTransactionAuthority,
  normalizeDate,
  transitionActivity,
} = require("./adapter-core");

async function resolveAuthContext(databaseId, uid) {
  const db = dbFor(databaseId);
  const userSnap = await db.collection("users").doc(uid).get();
  const user = userSnap.data() || {};
  if (!userSnap.exists || !user.family_id) throw new Error("not_family_member");
  const familyRef = db.collection("family").doc(user.family_id);
  const familySnap = await familyRef.get();
  const family = familySnap.data() || {};
  if (!familySnap.exists || family.deleted_at != null) throw new Error("family_not_found");
  if (!family.active_parent_user_ids?.includes(uid) || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
  const memberSnap = await familyRef.collection("members").doc(user.member_id).get();
  if (!memberSnap.exists || memberSnap.data()?.role !== "parent" || memberSnap.data()?.user_id !== uid) throw new Error("actor_member_mismatch");
  return { familyId: user.family_id, actorMemberId: user.member_id };
}
async function transitionTodoStatus(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  targetStatus,
  expectedUpdatedAt,
  operationId,
  occurredOn,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const canonicalOccurredOn = occurredOn == null ? null : occurredOn;
  if (canonicalOccurredOn !== null && !isStrictCivilDate(canonicalOccurredOn)) {
    throw new Error("invalid_occurred_on");
  }
  const activityId = deterministicActivityId(operationId, "status");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snapshot, activitySnap] = await Promise.all([
      transaction.get(ref),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: targetStatus === "done" ? ".todoDone" : ".todoUndone",
        todoId,
        status: targetStatus,
        occurredOn: targetStatus === "done" ? canonicalOccurredOn : null,
      });
      return {
        ok: true,
        todoId,
        status: targetStatus,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: normalizeDate(activitySnap.data()?.acknowledged_at || activitySnap.data()?.created_at)?.toISOString(),
        activityId,
        replayed: true,
      };
    }
    if (!snapshot.exists) throw new Error("todo_not_found");
    const todo = snapshot.data();
    const actual = normalizeDate(todo.updated_at);
    if (!actual || actual.getTime() !== expected.getTime()) throw new Error("stale_updated_at");
    if (!((todo.status === "pending" && targetStatus === "done") ||
        (todo.status === "done" && targetStatus === "pending"))) {
      throw new Error("invalid_status_transition");
    }
    const fields = {
      status: targetStatus,
      completed_at: targetStatus === "done" ? now : null,
      completed_by: targetStatus === "done" ? actorMemberId : null,
      occurred_on: targetStatus === "done" ? canonicalOccurredOn : null,
      updated_at: now,
      updated_by: actorMemberId,
    };
    const actor = authority.actorSnap.data();
    let subjectName = null;
    if (todo.subject_member_id === actorMemberId) {
      subjectName = actor.name || null;
    } else if (todo.subject_member_id) {
      const subjectSnap = await transaction.get(
        familyRef.collection("members").doc(todo.subject_member_id)
      );
      subjectName = subjectSnap.exists ? subjectSnap.data()?.name || null : null;
    }
    const before = {
      ...dataWithId(snapshot),
      subject_name: subjectName,
      completer_name: todo.completed_by === actorMemberId ? actor.name || null : null,
    };
    const after = {
      id: todoId,
      ...todo,
      ...fields,
      subject_name: subjectName,
      completer_name: targetStatus === "done" ? actor.name || null : null,
    };
    transaction.update(ref, fields);
    transaction.create(activityRef, transitionActivity({
      action: targetStatus === "done" ? ".todoDone" : ".todoUndone",
      familyId,
      actorMemberId,
      actor,
      targetTodoIds: [todoId],
      before: [before],
      after: [after],
      previousStatus: todo.status,
      now,
      operationId,
    }));
    return {
      ok: true,
      todoId,
      status: targetStatus,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId,
      replayed: false,
    };
  });
}
async function archiveTodo(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  expectedUpdatedAt,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(operationId, "archive");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snap, activitySnap] = await Promise.all([
      transaction.get(todoRef),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: ".todoArchived",
        todoId,
        status: "archived",
      });
      return {
        ok: true,
        todoId,
        status: "archived",
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: normalizeDate(activitySnap.data()?.acknowledged_at || activitySnap.data()?.created_at)?.toISOString(),
        activityId,
        replayed: true,
      };
    }
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const actual = normalizeDate(todo.updated_at);
    if (!actual || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!["pending", "done", "skipped"].includes(todo.status)) throw new Error("invalid_archive_transition");
    const fields = { ...archiveFields(todo.status, now, todo, actorMemberId) };
    transaction.update(todoRef, fields);
    transaction.create(activityRef, transitionActivity({
      action: ".todoArchived",
      familyId,
      actorMemberId,
      actor: authority.actorSnap.data(),
      targetTodoIds: [todoId],
      before: [todo],
      after: [{ ...todo, ...fields }],
      previousStatus: todo.status,
      now,
      operationId,
    }));
    return {
      ok: true,
      todoId,
      status: "archived",
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId,
      replayed: false,
    };
  });
}

async function restoreTodo(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  expectedUpdatedAt,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(operationId, "restore");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snap, activitySnap] = await Promise.all([
      transaction.get(todoRef),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { after, updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: ".todoRestored",
        todoId,
      });
      if (!["pending", "done", "skipped"].includes(after.status)) throw new Error("invalid_idempotency_receipt");
      return {
        ok: true,
        todoId,
        status: after.status,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: normalizeDate(activitySnap.data()?.acknowledged_at || activitySnap.data()?.created_at)?.toISOString(),
        activityId,
        replayed: true,
      };
    }
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const actual = normalizeDate(todo.updated_at);
    if (!actual || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (todo.status !== "archived" ||
        !["pending", "done", "skipped"].includes(todo.previous_status)) {
      throw new Error("invalid_restore_transition");
    }
    const provenance = todo.completion_provenance;
    const fields = {
      status: todo.previous_status,
      previous_status: null,
      pending_purge_at: null,
      completed_at: provenance?.status === "done" ? provenance.completed_at : null,
      completed_by: provenance?.status === "done" ? provenance.completed_by : null,
      completion_provenance: null,
      updated_at: now,
      updated_by: actorMemberId,
    };
    transaction.update(todoRef, fields);
    transaction.create(activityRef, transitionActivity({
      action: ".todoRestored",
      familyId,
      actorMemberId,
      actor: authority.actorSnap.data(),
      targetTodoIds: [todoId],
      before: [todo],
      after: [{ ...todo, ...fields }],
      previousStatus: "archived",
      now,
      operationId,
    }));
    return {
      ok: true,
      todoId,
      status: fields.status,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId,
      replayed: false,
    };
  });
}

async function hardDeleteExpiredTodo(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  expectedUpdatedAt,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const receiptRef = familyRef.collection("operationReceipts").doc(operationId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const receiptSnap = await transaction.get(receiptRef);
    if (receiptSnap.exists) {
      const receipt = receiptSnap.data() || {};
      if (receipt.type !== "permanentlyDeleteTodo" || receipt.todo_id !== todoId) {
        throw new Error("invalid_idempotency_receipt");
      }
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at);
      if (!acknowledgedAt) throw new Error("invalid_idempotency_receipt");
      return {
        ok: true,
        todoId,
        deletedActivityCount: Number(receipt.deleted_activity_count || 0),
        updatedAt: acknowledgedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
        replayed: true,
      };
    }
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const expected = new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!isExpiredArchivedTodo(todo, now)) throw new Error("todo_not_expired");
    const activities = await transaction.get(
      familyRef.collection("activities").where("target_todo_ids", "array-contains", todoId).limit(MAX_WRITES - 1),
    );
    if (activities.size >= MAX_WRITES - 1) throw new Error("too_many_activity_references");
    transaction.delete(todoRef);
    activities.docs.forEach((activity) => transaction.delete(activity.ref));
    transaction.create(receiptRef, {
      type: "permanentlyDeleteTodo",
      todo_id: todoId,
      deleted_activity_count: activities.size,
      acknowledged_at: now,
      updated_at: now,
    });
    return {
      ok: true,
      todoId,
      deletedActivityCount: activities.size,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      replayed: false,
    };
  });
}

const {
  deterministicSubscriptionId,
  deterministicTodoId,
  approvedGuideVersion,
  canonicalGuideTodo,
  unsubscribeGuide,
} = require("./subscriptions");

function validateLifecycleReceipt(receipt, { action, todoId, status, occurredOn }) {
  if (!receipt || receipt.action !== action
    || !Array.isArray(receipt.target_todo_ids)
    || receipt.target_todo_ids.length !== 1
    || receipt.target_todo_ids[0] !== todoId) {
    throw new Error("invalid_idempotency_receipt");
  }
  const after = receipt.after_snapshot?.[0];
  const updatedAt = normalizeDate(after?.updated_at);
  const createdAt = normalizeDate(receipt.created_at);
  if (!after || after.id !== todoId
    || (status !== undefined && after.status !== status)
    || (occurredOn !== undefined && (after.occurred_on ?? null) !== occurredOn)
    || !updatedAt || !createdAt) {
    throw new Error("invalid_idempotency_receipt");
  }
  return { after, updatedAt };
}

module.exports = {
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
};
