const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const {
  planExpiredTodoPurge,
  planMemberAnchorRecalculation,
  planMemberHardDeleteCascade,
  planChainShiftCommit,
} = require("./lifecycle");

function dbFor(databaseId) {
  return getFirestore(databaseId);
}

function dataWithId(snapshot) {
  return { id: snapshot.id, ...snapshot.data() };
}

async function queryFamilyTodos(db, familyId, memberId = null) {
  let query = db.collection("family").doc(familyId).collection("todos");
  if (memberId) query = query.where("subject_member_id", "==", memberId);
  const snapshot = await query.get();
  return snapshot.docs.map(dataWithId);
}

async function queryFamilySubscriptions(db, familyId, memberId = null) {
  let query = db.collection("family").doc(familyId).collection("guideSubscriptions");
  if (memberId) query = query.where("subject_member_id", "==", memberId);
  const snapshot = await query.get();
  return snapshot.docs.map(dataWithId);
}

async function purgeExpiredArchivedTodos(databaseId, now = new Date(), limit = 250) {
  const db = dbFor(databaseId);
  const todoSnapshot = await db.collectionGroup("todos")
    .where("status", "==", "archived")
    .where("pending_purge_at", "<=", now)
    .limit(limit)
    .get();

  const todos = todoSnapshot.docs.map(dataWithId);
  const todoRefs = new Map(todoSnapshot.docs.map((doc) => [doc.id, doc.ref]));
  const activityRefsById = new Map();
  for (const todo of todos) {
    const familyRef = todoRefs.get(todo.id).parent.parent;
    const activities = await familyRef.collection("activities")
      .where("target_todo_ids", "array-contains", todo.id)
      .get();
    for (const doc of activities.docs) activityRefsById.set(doc.ref.path, doc.ref);
  }

  const plan = planExpiredTodoPurge({
    todos,
    activities: [...activityRefsById.values()].map((ref) => ({ id: ref.path, target_todo_ids: [] })),
  }, now);

  const batch = db.batch();
  for (const ref of todoRefs.values()) batch.delete(ref);
  for (const ref of activityRefsById.values()) batch.delete(ref);
  if (todoRefs.size || activityRefsById.size) await batch.commit();
  return { todoCount: todoRefs.size, activityCount: activityRefsById.size, plannedTodoIds: plan.todoIds };
}

async function recalculateMemberAnchors(databaseId, familyId, memberId, beforeMember, afterMember, now = new Date()) {
  const db = dbFor(databaseId);
  const todos = await queryFamilyTodos(db, familyId, memberId);
  const updates = planMemberAnchorRecalculation({ todos }, memberId, beforeMember, afterMember, now);
  if (!updates.length) return { updatedTodoIds: [] };
  const batch = db.batch();
  const familyRef = db.collection("family").doc(familyId);
  for (const update of updates) {
    batch.update(familyRef.collection("todos").doc(update.id), update.fields);
  }
  await batch.commit();
  return { updatedTodoIds: updates.map((update) => update.id) };
}

async function cascadeMemberHardDelete(databaseId, familyId, memberId, now = new Date()) {
  const db = dbFor(databaseId);
  const [todos, subscriptions] = await Promise.all([
    queryFamilyTodos(db, familyId, memberId),
    queryFamilySubscriptions(db, familyId, memberId),
  ]);
  const plan = planMemberHardDeleteCascade({ todos, subscriptions }, memberId, now);
  const batch = db.batch();
  const familyRef = db.collection("family").doc(familyId);
  for (const update of plan.todoUpdates) {
    batch.update(familyRef.collection("todos").doc(update.id), update.fields);
  }
  for (const id of plan.subscriptionIds) {
    batch.delete(familyRef.collection("guideSubscriptions").doc(id));
  }
  for (const activity of plan.activities) {
    batch.create(familyRef.collection("activities").doc(), activity);
  }
  if (plan.todoUpdates.length || plan.subscriptionIds.length || plan.activities.length) await batch.commit();
  return {
    archivedTodoIds: plan.todoUpdates.map((update) => update.id),
    deletedSubscriptionIds: plan.subscriptionIds,
  };
}

async function commitChainShift(databaseId, familyId, actorMemberId, updates, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoIds = updates.map((update) => update.id);
  const todoSnapshots = await db.getAll(...todoIds.map((id) => familyRef.collection("todos").doc(id)));
  const beforeTodos = todoSnapshots.filter((snap) => snap.exists).map(dataWithId);
  const result = planChainShiftCommit({ beforeTodos, updates, actorMemberId, now });
  const batch = db.batch();
  if (!result.ok) {
    batch.create(familyRef.collection("activities").doc(), result.activity);
    await batch.commit();
    return result;
  }
  for (const update of result.todoUpdates) {
    batch.update(familyRef.collection("todos").doc(update.id), update.fields);
  }
  batch.create(familyRef.collection("activities").doc(), {
    action: ".todoShifted",
    created_by: actorMemberId,
    target_todo_ids: todoIds,
    before_snapshot: beforeTodos,
    after_snapshot: result.todoUpdates.map((update) => ({ ...update.before, ...update.fields })),
    previous_status: null,
    created_at: now,
  });
  await batch.commit();
  return { ok: true, updatedTodoIds: todoIds };
}

function serverTimestamp() {
  return FieldValue.serverTimestamp();
}

module.exports = {
  dbFor,
  purgeExpiredArchivedTodos,
  recalculateMemberAnchors,
  cascadeMemberHardDelete,
  commitChainShift,
  serverTimestamp,
};
