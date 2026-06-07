const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const {
  planExpiredTodoPurge,
  planMemberAnchorRecalculation,
  planMemberHardDeleteCascade,
  planCriticalGuideUpgrade,
  planChainShiftCommit,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  familyHardDeleteEligibility,
} = require("./lifecycle");

function dbFor(databaseId) {
  return getFirestore(databaseId);
}

function dataWithId(snapshot) {
  return { id: snapshot.id, ...snapshot.data() };
}

function normalizeDate(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (typeof value === "string" || typeof value === "number") {
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }
  return null;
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

async function purgeExpiredDeletedFamilies(databaseId, now = new Date(), limit = 25, batchLimit = 400) {
  const db = dbFor(databaseId);
  const familySnapshot = await db.collection("family")
    .where("scheduled_hard_delete_at", "<=", now)
    .limit(limit)
    .get();

  const results = [];
  for (const familyDoc of familySnapshot.docs) {
    const family = { id: familyDoc.id, ...familyDoc.data() };
    const eligibility = familyHardDeleteEligibility(family, now);
    if (!eligibility.eligible) {
      results.push({ familyId: familyDoc.id, ok: false, reason: eligibility.reason });
      continue;
    }
    const cleanup = await clearFamilyUserLinks(db, familyDoc.id, eligibility.userIds, now);
    const deletion = await deleteFamilySubcollectionChunk(familyDoc.ref, batchLimit);
    if (!deletion.remaining) {
      await familyDoc.ref.delete();
    }
    results.push({
      familyId: familyDoc.id,
      ok: true,
      userLinkCount: cleanup.userLinkCount,
      deletedSubcollectionCount: deletion.deletedCount,
      remaining: deletion.remaining,
      familyDeleted: !deletion.remaining,
    });
  }
  return {
    familyCount: results.filter((row) => row.ok).length,
    skippedCount: results.filter((row) => !row.ok).length,
    results,
  };
}

async function clearFamilyUserLinks(db, familyId, userIds, now) {
  const batch = db.batch();
  let userLinkCount = 0;
  for (const uid of userIds) {
    const ref = db.collection("users").doc(uid);
    const snap = await ref.get();
    if (!snap.exists) continue;
    const user = snap.data() || {};
    if (user.family_id !== familyId) continue;
    batch.update(ref, {
      family_id: null,
      member_id: null,
      updated_at: now,
    });
    userLinkCount += 1;
  }
  if (userLinkCount) await batch.commit();
  return { userLinkCount };
}

async function deleteFamilySubcollectionChunk(familyRef, batchLimit) {
  let remainingBudget = batchLimit;
  let deletedCount = 0;
  let remaining = false;
  const batch = familyRef.firestore.batch();

  for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
    if (remainingBudget <= 0) {
      remaining = true;
      break;
    }
    const snapshot = await familyRef.collection(name).limit(remainingBudget).get();
    for (const doc of snapshot.docs) {
      batch.delete(doc.ref);
      deletedCount += 1;
      remainingBudget -= 1;
    }
    if (snapshot.size === 0) continue;
    const probe = await familyRef.collection(name).limit(1).get();
    if (!probe.empty && remainingBudget <= 0) remaining = true;
  }

  if (deletedCount) await batch.commit();
  if (!remaining) {
    for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
      const probe = await familyRef.collection(name).limit(1).get();
      if (!probe.empty) {
        remaining = true;
        break;
      }
    }
  }
  return { deletedCount, remaining };
}

async function acceptJoinFamily(databaseId, { familyId, userId, inviteToken, children = [] }, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const inviteRef = familyRef.collection("invites").doc(inviteToken);
  const userRef = db.collection("users").doc(userId);
  const parentMemberRef = familyRef.collection("members").doc();
  const childMemberRefs = children.map(() => familyRef.collection("members").doc());

  await db.runTransaction(async (transaction) => {
    const [familySnap, inviteSnap, userSnap] = await Promise.all([
      transaction.get(familyRef),
      transaction.get(inviteRef),
      transaction.get(userRef),
    ]);
    if (!familySnap.exists) throw new Error("family_not_found");
    const family = familySnap.data() || {};
    if (family.deleted_at != null) throw new Error("family_deleted");
    if (!inviteSnap.exists) throw new Error("invite_not_found");
    const invite = inviteSnap.data() || {};
    if (invite.used !== false) throw new Error("invite_already_used");
    const expiresAt = typeof invite.expires_at?.toDate === "function" ? invite.expires_at.toDate() : invite.expires_at;
    if (expiresAt && expiresAt < now) throw new Error("invite_expired");
    const user = userSnap.data() || {};
    if (user.family_id != null) throw new Error("already_in_family");

    transaction.update(familyRef, {
      user_ids: FieldValue.arrayUnion(userId),
      active_parent_user_ids: FieldValue.arrayUnion(userId),
      archived_parent_user_ids: FieldValue.arrayRemove(userId),
      updated_at: now,
    });
    transaction.set(parentMemberRef, {
      name: "",
      gender: "",
      birth_date: null,
      role: "parent",
      user_id: userId,
      created_at: now,
      updated_at: now,
    });
    children.forEach((child, index) => {
      const birthDate = normalizeDate(child.birthDate || child.birth_date);
      transaction.set(childMemberRefs[index], {
        name: child.name,
        gender: child.gender,
        birth_date: birthDate,
        is_born: child.isBorn ?? child.is_born ?? true,
        role: "child",
        user_id: null,
        created_at: now,
        updated_at: now,
      });
    });
    transaction.update(userRef, {
      family_id: familyId,
      member_id: parentMemberRef.id,
      updated_at: now,
    });
    transaction.update(inviteRef, {
      used: true,
      used_by: userId,
      updated_at: now,
    });
  });

  return {
    familyId,
    parentMemberId: parentMemberRef.id,
    childMemberIds: childMemberRefs.map((ref) => ref.id),
  };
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

async function applyCriticalGuideUpgrade(databaseId, guideId, guideData, toVersion, now = new Date()) {
  const db = dbFor(databaseId);
  const subscriptionSnapshot = await db.collectionGroup("guideSubscriptions")
    .where("guide_id", "==", guideId)
    .where("guide_version", "<", toVersion)
    .get();
  const familyGroups = new Map();
  for (const subscriptionSnap of subscriptionSnapshot.docs) {
    const familyRef = subscriptionSnap.ref.parent.parent;
    if (!familyRef) continue;
    const key = familyRef.id;
    if (!familyGroups.has(key)) familyGroups.set(key, { familyRef, subscriptions: [] });
    familyGroups.get(key).subscriptions.push(dataWithId(subscriptionSnap));
  }

  let updatedTodoCount = 0;
  let updatedSubscriptionCount = 0;
  let activityCount = 0;
  for (const { familyRef, subscriptions } of familyGroups.values()) {
    const memberIds = [...new Set(subscriptions.map((row) => row.subject_member_id).filter(Boolean))];
    const [memberSnaps, todoSnapsBySubscription] = await Promise.all([
      Promise.all(memberIds.map((memberId) => familyRef.collection("members").doc(memberId).get())),
      Promise.all(subscriptions.map(async (subscription) => ({
        subscriptionId: subscription.id,
        snapshot: await familyRef.collection("todos")
          .where("subscription_id", "==", subscription.id)
          .get(),
      }))),
    ]);
    const members = memberSnaps.filter((snap) => snap.exists).map(dataWithId);
    const todos = todoSnapsBySubscription.flatMap(({ snapshot }) => snapshot.docs.map((doc) => ({
      ref: doc.ref,
      ...dataWithId(doc),
    })));
    const plan = planCriticalGuideUpgrade({
      subscriptions,
      todos,
      members,
      guide: { id: guideId, ...guideData },
      toVersion,
      now,
    });
    if (!plan.todoUpdates.length && !plan.subscriptionUpdates.length) continue;
    const batch = db.batch();
    for (const update of plan.subscriptionUpdates) {
      batch.update(familyRef.collection("guideSubscriptions").doc(update.id), update.fields);
    }
    for (const update of plan.todoUpdates) {
      batch.update(update.ref, update.fields);
    }
    for (const activity of plan.activities) {
      batch.create(familyRef.collection("activities").doc(), activity);
    }
    await batch.commit();
    updatedTodoCount += plan.todoUpdates.length;
    updatedSubscriptionCount += plan.subscriptionUpdates.length;
    activityCount += plan.activities.length;
  }
  return { ok: true, updatedTodoCount, updatedSubscriptionCount, activityCount };
}

function serverTimestamp() {
  return FieldValue.serverTimestamp();
}

module.exports = {
  dbFor,
  purgeExpiredArchivedTodos,
  purgeExpiredDeletedFamilies,
  acceptJoinFamily,
  recalculateMemberAnchors,
  cascadeMemberHardDelete,
  validateChainShiftActor,
  commitChainShift,
  applyCriticalGuideUpgrade,
  serverTimestamp,
};
