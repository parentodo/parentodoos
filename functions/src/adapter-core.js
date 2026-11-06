const { getFirestore } = require("firebase-admin/firestore");
const { MAX_WRITES } = require("./lifecycle-operations");

function dbFor(databaseId) {
  return process.env.FIRESTORE_EMULATOR_HOST ? getFirestore() : getFirestore(databaseId);
}

function dataWithId(snapshot) {
  return { id: snapshot.id, ...snapshot.data() };
}
async function assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId) {
  if (!uid || !familyId || !actorMemberId) throw new Error("not_family_member");
  const userRef = db.collection("users").doc(uid);
  const familyRef = db.collection("family").doc(familyId);
  const actorRef = familyRef.collection("members").doc(actorMemberId);
  const [userSnap, familySnap, actorSnap] = await Promise.all([
    transaction.get(userRef),
    transaction.get(familyRef),
    transaction.get(actorRef),
  ]);
  const user = userSnap.data() || {};
  const family = familySnap.data() || {};
  const actor = actorSnap.data() || {};
  if (!userSnap.exists || user.family_id !== familyId || user.member_id !== actorMemberId) throw new Error("not_family_member");
  if (!familySnap.exists || family.deleted_at != null) throw new Error("family_deleted");
  if (!Array.isArray(family.active_parent_user_ids) || !family.active_parent_user_ids.includes(uid)
    || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
  if (!actorSnap.exists || actor.role !== "parent" || actor.user_id !== uid
    || actor.archived_at != null || actor.deleted_at != null) throw new Error("actor_member_mismatch");
  return { userSnap, familySnap, actorSnap };
}
function activityTodoSnapshot(todo = {}) {
  const todoId = todo.todo_id || todo.id || null;
  return { ...todo, id: todoId, todo_id: todoId };
}
function anchorActivitySnapshot(todo = {}) {
  const snapshot = activityTodoSnapshot(todo);
  const fields = [
    "id", "todo_id", "title", "status", "window_start", "window_end", "precision",
    "shift_intent", "subject_kind", "subject_member_id", "guide_id", "guide_version",
    "subscription_id", "updated_by", "updated_at", "completed_by", "completed_at",
    "occurred_on",
  ];
  return Object.fromEntries(fields.filter((key) => snapshot[key] !== undefined)
    .map((key) => [key, snapshot[key]]));
}

function activitySnapshots(todos = []) {
  return todos.map(activityTodoSnapshot);
}

function activityActorFields(actorMemberId = null, actor = null) {
  if (!actorMemberId || actorMemberId === "system") {
    return { created_by: "system", actor_member_id: null, actor_name: null };
  }
  return {
    created_by: actorMemberId,
    actor_member_id: actorMemberId,
    actor_name: typeof actor?.name === "string" ? actor.name : null,
  };
}

function transitionActivity({ action, familyId, actorMemberId = null, actor = null, targetTodoIds = [], before = [], after = [], previousStatus = null, now, operationId, extra = {} }) {
  return {
    action,
    family_id: familyId,
    ...activityActorFields(actorMemberId, actor),
    target_todo_ids: targetTodoIds,
    before_snapshot: activitySnapshots(before),
    after_snapshot: activitySnapshots(after),
    previous_status: previousStatus,
    created_at: now,
    acknowledged_at: now,
    operation_id: operationId,
    ...extra,
  };
}

function normalizeDate(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (typeof value.toDate === "function") return normalizeDate(value.toDate());
  if (typeof value === "string" || typeof value === "number") {
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }
  return null;
}
const TODO_DATE_FIELDS = [
  "created_at",
  "updated_at",
  "due_at",
  "completed_at",
  "archived_at",
  "deleted_at",
  "pending_purge_at",
];

function callableTodoSnapshot(todo) {
  return Object.fromEntries(Object.entries(todo)
    .filter(([key]) => key !== "todo_id")
    .map(([key, value]) => {
      if (!TODO_DATE_FIELDS.includes(key) || value == null) return [key, value];
      const date = normalizeDate(value);
      return [key, date ? date.toISOString() : value];
    }));
}

async function queryFamilyTodos(db, familyId, memberId = null) {
  let query = db.collection("family").doc(familyId).collection("todos");
  if (memberId) query = query.where("subject_member_id", "==", memberId);
  const rows = [];
  let cursor = null;
  while (true) {
    let page = query.orderBy("__name__").limit(MAX_WRITES - 1);
    if (cursor) page = page.startAfter(cursor);
    const snapshot = await page.get();
    rows.push(...snapshot.docs.map(dataWithId));
    if (snapshot.empty || snapshot.size < MAX_WRITES - 1) break;
    cursor = snapshot.docs[snapshot.docs.length - 1];
  }
  return rows;
}

async function queryFamilySubscriptions(db, familyId, memberId = null) {
  let query = db.collection("family").doc(familyId).collection("guideSubscriptions");
  if (memberId) query = query.where("subject_member_id", "==", memberId);
  const rows = [];
  let cursor = null;
  while (true) {
    let page = query.orderBy("__name__").limit(MAX_WRITES - 1);
    if (cursor) page = page.startAfter(cursor);
    const snapshot = await page.get();
    rows.push(...snapshot.docs.map(dataWithId));
    if (snapshot.empty || snapshot.size < MAX_WRITES - 1) break;
    cursor = snapshot.docs[snapshot.docs.length - 1];
  }
  return rows;
}

module.exports = {
  dbFor,
  dataWithId,
  assertTransactionAuthority,
  activityTodoSnapshot,
  anchorActivitySnapshot,
  activitySnapshots,
  activityActorFields,
  transitionActivity,
  normalizeDate,
  callableTodoSnapshot,
  queryFamilyTodos,
  queryFamilySubscriptions,
};
