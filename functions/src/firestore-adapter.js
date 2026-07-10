const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const {
  planExpiredTodoPurge,
  planMemberAnchorRecalculation,
  planMemberHardDeleteCascade,
  planCriticalGuideUpgrade,
  planChainShiftCommit,
  archiveFields,
  isExpiredArchivedTodo,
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

async function commitChainShift(databaseId, uid, targetTodoId, chainIntent, expectedUpdatedAtByTodoId, now = new Date()) {
  const db = dbFor(databaseId);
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

    const targetRef = scopedFamilyRef.collection("todos").doc(targetTodoId);
    const targetSnapshot = await transaction.get(targetRef);
    if (!targetSnapshot.exists) throw new Error("todo_not_found");
    const target = dataWithId(targetSnapshot);
    if (target.status !== "pending") throw new Error("target_not_pending");
    const scopeKey = target.subscription_id ? "subscription_id" : "guide_id";
    let scopeSnapshot;
    if (target.subscription_id || target.guide_id) {
      scopeSnapshot = await transaction.get(scopedFamilyRef.collection("todos")
        .where(scopeKey, "==", target.subscription_id || target.guide_id));
    }
    const candidates = scopeSnapshot
      ? scopeSnapshot.docs.map(dataWithId).filter((todo) => todo.status === "pending"
        && todo.subject_member_id === target.subject_member_id)
      : [target];
    candidates.sort((a, b) => (a.sort_order ?? 0) - (b.sort_order ?? 0) || a.id.localeCompare(b.id));
    const targetIndex = candidates.findIndex((todo) => todo.id === targetTodoId);
    if (targetIndex < 0) throw new Error("target_not_in_scope");
    const predecessor = [...candidates.slice(0, targetIndex)].reverse()[0];
    const beforeTodos = [...(predecessor ? [predecessor] : []), ...candidates.slice(targetIndex)];
    const result = planChainShiftCommit({
      beforeTodos,
      targetTodoId,
      chainIntent,
      expectedUpdatedAtByTodoId,
      actorMemberId: memberId,
      now,
    });
    const activityRef = scopedFamilyRef.collection("activities").doc();
    if (!result.ok) {
      transaction.create(activityRef, { ...result.activity, family_id: familyId });
      return result;
    }
    for (const update of result.todoUpdates) {
      transaction.update(scopedFamilyRef.collection("todos").doc(update.id), update.fields);
    }
    transaction.create(activityRef, {
      action: ".todoShifted",
      family_id: familyId,
      created_by: memberId,
      target_todo_ids: result.todoUpdates.map((update) => update.id).sort(),
      before_snapshot: beforeTodos,
      after_snapshot: result.todoUpdates.map((update) => ({ ...update.before, ...update.fields })),
      previous_status: null,
      created_at: now,
    });
    return { ok: true, updatedTodoIds: result.todoUpdates.map((update) => update.id).sort() };
  });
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
async function transitionTodoStatus(databaseId, familyId, actorMemberId, todoId, targetStatus, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const ref = db.collection("family").doc(familyId).collection("todos").doc(todoId);
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw new Error("todo_not_found");
    const todo = snapshot.data();
    if (!expectedUpdatedAt) throw new Error("expected_updated_at_required");
    const expected = expectedUpdatedAt instanceof Date ? expectedUpdatedAt : new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || Number.isNaN(actual.getTime()) || actual.getTime() !== expected.getTime()) throw new Error("stale_updated_at");
    if (!((todo.status === "pending" && targetStatus === "done")
      || (todo.status === "done" && targetStatus === "pending"))) throw new Error("invalid_status_transition");
    const fields = { status: targetStatus, completed_at: targetStatus === "done" ? now : null, completed_by: targetStatus === "done" ? actorMemberId : null, updated_at: now, updated_by: actorMemberId };
    transaction.update(ref, fields);
    transaction.create(db.collection("family").doc(familyId).collection("activities").doc(), {
      action: targetStatus === "done" ? ".todoDone" : ".todoUndone", family_id: familyId, created_by: actorMemberId,
      target_todo_ids: [todoId], before_snapshot: [dataWithId(snapshot)],
      after_snapshot: [{ id: todoId, ...todo, ...fields }], previous_status: todo.status, created_at: now,
    });
    return { ok: true, todoId, status: targetStatus };
  });
}
async function archiveTodo(databaseId, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  return db.runTransaction(async (transaction) => {
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const expected = new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!["pending", "done", "skipped"].includes(todo.status)) throw new Error("invalid_archive_transition");
    const fields = archiveFields(todo.status, now);
    transaction.update(todoRef, { ...fields, updated_by: actorMemberId });
    transaction.create(familyRef.collection("activities").doc(), {
      family_id: familyId, action: ".todoArchived", created_by: actorMemberId,
      target_todo_ids: [todoId], before_snapshot: [todo],
      after_snapshot: [{ ...todo, ...fields, updated_by: actorMemberId }],
      previous_status: todo.status, created_at: now,
    });
    return { ok: true, todoId, status: "archived" };
  });
}

async function restoreTodo(databaseId, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  return db.runTransaction(async (transaction) => {
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const expected = new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (todo.status !== "archived" || !["pending", "done", "skipped"].includes(todo.previous_status)) throw new Error("invalid_restore_transition");
    const fields = { status: todo.previous_status, previous_status: null, pending_purge_at: null, updated_at: now, updated_by: actorMemberId };
    transaction.update(todoRef, fields);
    transaction.create(familyRef.collection("activities").doc(), {
      family_id: familyId, action: ".todoRestored", created_by: actorMemberId,
      target_todo_ids: [todoId], before_snapshot: [todo],
      after_snapshot: [{ ...todo, ...fields }], previous_status: "archived", created_at: now,
    });
    return { ok: true, todoId, status: fields.status };
  });
}

async function hardDeleteExpiredTodo(databaseId, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  return db.runTransaction(async (transaction) => {
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const expected = new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!isExpiredArchivedTodo(todo, now)) throw new Error("todo_not_expired");
    const activities = await transaction.get(familyRef.collection("activities").where("target_todo_ids", "array-contains", todoId));
    transaction.delete(todoRef);
    activities.docs.forEach((activity) => transaction.delete(activity.ref));
    return { ok: true, todoId, deletedActivityCount: activities.size };
  });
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
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
  applyCriticalGuideUpgrade,
  serverTimestamp,
};
