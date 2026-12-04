const {
  archiveFields,
  isExpiredArchivedTodo,
  isStrictCivilDate,
} = require("./lifecycle");
const { requireOperationId } = require("./chain-shift");
const { restoredWindowFields } = require("./restore-window");
const {
  dbFor,
  dataWithId,
  assertTransactionAuthority,
  normalizeDate,
} = require("./adapter-core");

// One read-only transaction: the last parent's departure clears the user's link and deletes the family in one commit,
// so these reads see both changes or neither, and a departed parent gets not_family_member.
async function resolveAuthContext(databaseId, uid) {
  const db = dbFor(databaseId);
  return db.runTransaction(async (transaction) => {
    const userSnap = await transaction.get(db.collection("users").doc(uid));
    const user = userSnap.data() || {};
    if (!userSnap.exists || !user.family_id) throw new Error("not_family_member");
    const familyRef = db.collection("family").doc(user.family_id);
    const familySnap = await transaction.get(familyRef);
    const family = familySnap.data() || {};
    if (!familySnap.exists || family.deleted_at != null) throw new Error("family_not_found");
    if (!family.active_parent_user_ids?.includes(uid) || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
    const memberSnap = await transaction.get(familyRef.collection("members").doc(user.member_id));
    if (!memberSnap.exists || memberSnap.data()?.role !== "parent" || memberSnap.data()?.user_id !== uid) throw new Error("actor_member_mismatch");
    return { familyId: user.family_id, actorMemberId: user.member_id };
  }, { readOnly: true });
}
// LC-PROV (#103, owner 2026-11-24): a hand archive or restore of one Todo clears its member-cascade mark, so a member
// restore brings back only the Todos its own cascade archived. The key is written only when the Todo has a mark, the
// same as the iOS client write, so the rules see no new key on an unmarked Todo.
function clearedCascadeMark(todo) {
  return todo.member_archive_provenance != null ? { member_archive_provenance: null } : {};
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
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const actual = normalizeDate(todo.updated_at);
    if (!actual || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!["pending", "done", "skipped"].includes(todo.status)) throw new Error("invalid_archive_transition");
    const fields = { ...archiveFields(todo.status, now, todo, actorMemberId), ...clearedCascadeMark(todo) };
    transaction.update(todoRef, fields);
    return {
      ok: true,
      todoId,
      status: "archived",
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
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
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const actual = normalizeDate(todo.updated_at);
    if (!actual || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (todo.status !== "archived" ||
        !["pending", "done", "skipped"].includes(todo.previous_status)) {
      throw new Error("invalid_restore_transition");
    }
    const provenance = todo.completion_provenance;
    const windowFields = await restoredWindowFields(transaction, familyRef, todo);
    const fields = {
      ...windowFields,
      status: todo.previous_status,
      previous_status: null,
      pending_purge_at: null,
      completed_at: provenance?.status === "done" ? provenance.completed_at : null,
      completed_by: provenance?.status === "done" ? provenance.completed_by : null,
      completion_provenance: null,
      ...clearedCascadeMark(todo),
      updated_at: now,
      updated_by: actorMemberId,
    };
    transaction.update(todoRef, fields);
    return {
      ok: true,
      todoId,
      status: fields.status,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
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
    transaction.delete(todoRef);
    transaction.create(receiptRef, {
      type: "permanentlyDeleteTodo",
      todo_id: todoId,
      acknowledged_at: now,
      updated_at: now,
    });
    return {
      ok: true,
      todoId,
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

module.exports = {
  resolveAuthContext,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
};
