const {
  deterministicOperationId,
  deterministicActivityId,
  operationManifest,
  MAX_WRITES,
  digest,
  leaseAvailable,
  targetRows,
  targetOrdinal,
} = require("./lifecycle-operations");
const { planMigration, MIGRATION_VERSION, isStrictCivilDate } = require("./data-model-migration");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const {
  planExpiredTodoPurge,
  planMemberAnchorRecalculation,
  planCriticalGuideUpgrade,
  planChainShiftCommit,
  resolveMemberAnchorDate,
  resolveWindow,
  archiveFields,
  isExpiredArchivedTodo,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  familyHardDeleteEligibility,
} = require("./lifecycle");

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
  return Object.fromEntries(Object.entries(todo).map(([key, value]) => {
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

async function purgeExpiredArchivedTodos(databaseId, now = new Date(), limit = 250) {
  const db = dbFor(databaseId);
  const todoSnapshot = await db.collectionGroup("todos")
    .where("status", "==", "archived")
    .where("pending_purge_at", "<=", now)
    .limit(limit)
    .get();

  const todos = todoSnapshot.docs.map(dataWithId);
  const todoRefs = new Map(todoSnapshot.docs.map((doc) => [doc.ref.path, doc.ref]));
  const activityRefsById = new Map();
  for (const doc of todoSnapshot.docs) {
    const todoRef = doc.ref;
    const familyRef = todoRef.parent.parent;
    const activities = await familyRef.collection("activities")
      .where("target_todo_ids", "array-contains", doc.id)
      .limit(Math.max(0, MAX_WRITES - todoRefs.size - activityRefsById.size - 1))
      .get();
    for (const activity of activities.docs) activityRefsById.set(activity.ref.path, activity.ref);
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
    const operation = await createLifecycleOperation(
      databaseId, familyDoc.id, "family-purge",
      FAMILY_HARD_DELETE_SUBCOLLECTIONS.map((name) => `${familyDoc.ref.path}/${name}`),
      {}, now, { subject: familyDoc.id },
    );
    const cleanup = await clearFamilyUserLinks(db, familyDoc.id, eligibility.userIds, now);
    const deletion = await deleteFamilySubcollectionChunk(familyDoc.ref, batchLimit);
    if (!deletion.remaining) {
      await familyDoc.ref.delete();
    }
    results.push({
      familyId: familyDoc.id,
      operationId: operation.operationId,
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
  let batch = db.batch();
  let batchWrites = 0;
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
    batchWrites += 1;
    userLinkCount += 1;
    if (batchWrites === MAX_WRITES) {
      await batch.commit();
      batch = db.batch();
      batchWrites = 0;
    }
  }
  if (batchWrites) await batch.commit();
  return { userLinkCount };
}

async function deleteFamilySubcollectionChunk(familyRef, batchLimit) {
  const limit = Math.max(1, Math.min(Number(batchLimit) || MAX_WRITES, MAX_WRITES));
  let remainingBudget = limit;
  let deletedCount = 0;
  let remaining = false;

  // Parent manifest documents do not delete their nested target items.
  const targetParents = await familyRef.collection("lifecycleOperationTargets").limit(remainingBudget).get();
  for (const parent of targetParents.docs) {
    if (remainingBudget <= 0) { remaining = true; break; }
    const items = await parent.ref.collection("items").limit(remainingBudget).get();
    if (items.empty) {
      const parentBatch = familyRef.firestore.batch();
      parentBatch.delete(parent.ref);
      await parentBatch.commit();
      deletedCount += 1;
      remainingBudget -= 1;
      continue;
    }
    const itemBatch = familyRef.firestore.batch();
    for (const item of items.docs) {
      itemBatch.delete(item.ref);
      deletedCount += 1;
      remainingBudget -= 1;
    }
    await itemBatch.commit();
    remaining = items.size >= limit || remainingBudget <= 0;
    if (remaining) break;
  }
  if (remainingBudget <= 0) remaining = true;
  if (!remaining) {
    const targetProbe = await familyRef.collection("lifecycleOperationTargets").limit(1).get();
    remaining = !targetProbe.empty;
  }
  if (remaining) return { deletedCount, remaining: true };

  const batch = familyRef.firestore.batch();
  for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
    if (remainingBudget <= 0) { remaining = true; break; }
    const snapshot = await familyRef.collection(name).limit(remainingBudget).get();
    for (const doc of snapshot.docs) {
      batch.delete(doc.ref);
      deletedCount += 1;
      remainingBudget -= 1;
    }
    if (snapshot.size > 0 && remainingBudget <= 0) remaining = true;
  }
  if (deletedCount) await batch.commit();
  if (!remaining) {
    for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
      const probe = await familyRef.collection(name).limit(1).get();
      if (!probe.empty) { remaining = true; break; }
    }
  }
  return { deletedCount, remaining };
}

async function acceptJoinFamily(databaseId, { uid, familyId, userId, inviteToken, children = [] }, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const inviteRef = familyRef.collection("invites").doc(inviteToken);
  const userRef = db.collection("users").doc(userId);
  const parentMemberRef = familyRef.collection("members").doc();
  const childMemberRefs = children.map(() => familyRef.collection("members").doc());

  await db.runTransaction(async (transaction) => {
    if (uid !== userId) throw new Error("auth_user_mismatch");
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
  const todos = await queryFamilyTodos(db, familyId);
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

async function reconcileLegacyTodoAliases(databaseId, familyId, todoId, before, after, authUid = null, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const { planLegacyDocumentAliasReconciliation } = require("./lifecycle");
  const result = planLegacyDocumentAliasReconciliation(before, after, now, before.revision ?? null, after.updated_by ?? null);
  const operationId = `alias-${digest({ familyId, todoId, revision: before.revision ?? 0 })}`;
  return db.runTransaction(async (transaction) => {
    const snap = await transaction.get(todoRef);
    if (!snap.exists) return { ok: true, skipped: true };
    const current = snap.data() || {};
    if (authUid && current.updated_by !== authUid) {
      result.quarantine = true;
      result.reconcile = false;
      result.reason = "updated_by_auth_mismatch";
    }
    const markerRef = familyRef.collection("lifecycleMarkers").doc(deterministicActivityId(operationId, "alias"));
    const checkpointRef = familyRef.collection("migrationMarkers").doc(`alias-${todoId}`);
    if (result.quarantine) {
      transaction.set(familyRef.collection("migrationQuarantine").doc(`${todoId}-${digest(result.reason).slice(0, 12)}`), {
        family_id: familyId, document_path: todoRef.path, reason: result.reason,
        before, after, created_at: now, operation_id: operationId,
      }, { merge: true });
      transaction.set(markerRef, { operation_id: operationId, status: "quarantined", reason: result.reason, updated_at: now }, { merge: true });
      return { ok: false, quarantined: true, reason: result.reason };
    }
    if (!result.reconcile) return { ok: true, skipped: true, reason: result.reason || "no_change" };
    if ((current.revision ?? null) !== (before.revision ?? null)) throw new Error("stale_revision");
    transaction.update(todoRef, result.fields);
    transaction.set(checkpointRef, { operation_id: operationId, document_path: todoRef.path, revision: result.checkpoint, status: "complete", updated_at: now }, { merge: true });
    transaction.set(markerRef, { operation_id: operationId, status: "complete", hash: digest(result.fields), updated_at: now }, { merge: true });
    transaction.create(familyRef.collection("activities").doc(deterministicActivityId(operationId, result.marker)), {
      action: ".todoAliasReconciled", created_by: "system", target_todo_ids: [todoId],
      before_snapshot: [before], after_snapshot: [{ ...before, ...result.fields }],
      previous_status: before.status || null, created_at: now,
    });
    return { ok: true, reconciled: true, revision: result.checkpoint };
  });
}
async function cascadeMemberHardDelete(databaseId, familyId, memberId, now = new Date()) {
  const db = dbFor(databaseId);
  const [todos, subscriptions] = await Promise.all([
    queryFamilyTodos(db, familyId, memberId),
    queryFamilySubscriptions(db, familyId, memberId),
  ]);
  const targetIds = [
    ...todos.filter((todo) => todo.status === "pending").map((todo) => `todo:${todo.id}`),
    ...subscriptions.filter((subscription) => subscription.subject_member_id === memberId).map((subscription) => `subscription:${subscription.id}`),
  ];
  const operation = await createLifecycleOperation(databaseId, familyId, "member-cascade", targetIds, {}, now);
  const completedTodoIds = new Set();
  const clearedSubscriptionIds = new Set();
  let result;
  do {
    result = await claimLifecycleOperationChunk(databaseId, familyId, operation.operationId, "member-cascade", async (transaction, target, familyRef) => {
      const isTodo = target.targetId.startsWith("todo:");
      const id = target.targetId.slice(target.targetId.indexOf(":") + 1);
      const ref = familyRef.collection(isTodo ? "todos" : "guideSubscriptions").doc(id);
      const snap = await transaction.get(ref);
      if (!snap.exists) return 0;
      const before = dataWithId(snap);
      if (isTodo) {
        if (before.status !== "pending") return 0;
        const fields = { ...archiveFields("pending", now), subscription_id: null };
        transaction.update(ref, fields);
        transaction.create(familyRef.collection("activities").doc(deterministicActivityId(operation.operationId, target.markerId)), { action: ".memberDeleted", created_by: "system", target_todo_ids: [id], before_snapshot: [before], after_snapshot: [{ ...before, ...fields }], previous_status: "pending", created_at: now });
        completedTodoIds.add(id);
        return 2;
      } else {
        if (before.subject_member_id !== memberId) return 0;
        transaction.update(ref, { subject_member_id: null, member_deleted_at: now, deleted_subscription_snapshot: before, updated_at: now });
        clearedSubscriptionIds.add(id);
        return 1;
      }
    }, now, 1);
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async () => {}, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");
  return { operationId: operation.operationId, archivedTodoIds: [...completedTodoIds].sort(), clearedSubscriptionIds: [...clearedSubscriptionIds].sort(), state: result.state };
}
async function cascadeMemberArchive(databaseId, familyId, memberId, now = new Date(), restore = false) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todos = await queryFamilyTodos(db, familyId, memberId);
  const candidates = restore
    ? todos.filter((todo) => todo.status === "archived"
      && todo.member_archive_provenance?.member_id === memberId
      && ["pending", "done", "skipped"].includes(todo.previous_status))
    : todos.filter((todo) => todo.status === "pending");
  const operation = await createLifecycleOperation(
    databaseId,
    familyId,
    restore ? "member-restore-cascade" : "member-archive-cascade",
    candidates.map((todo) => `todo:${todo.id}`),
    {},
    now,
    { subject: memberId },
  );
  let result;
  do {
    result = await claimLifecycleOperationChunk(
      databaseId,
      familyId,
      operation.operationId,
      restore ? "member-restore" : "member-archive",
      async (transaction, target) => {
        const id = target.targetId.slice(target.targetId.indexOf(":") + 1);
        const ref = familyRef.collection("todos").doc(id);
        const snap = await transaction.get(ref);
        if (!snap.exists) return 0;
        const before = dataWithId(snap);
        if (restore) {
          const provenance = before.member_archive_provenance;
          if (before.status !== "archived" || provenance?.member_id !== memberId
            || !["pending", "done", "skipped"].includes(before.previous_status)) return 0;
          const fields = {
            status: before.previous_status,
            archived_at: null,
            archived_by: null,
            deleted_at: null,
            pending_purge_at: null,
            previous_status: null,
            member_archive_provenance: null,
            updated_at: now,
          };
          transaction.update(ref, fields);
          transaction.create(familyRef.collection("activities").doc(
            deterministicActivityId(operation.operationId, target.markerId),
          ), {
            action: ".memberRestored",
            created_by: "system",
            target_todo_ids: [id],
            before_snapshot: [before],
            after_snapshot: [{ ...before, ...fields }],
            previous_status: before.previous_status,
            created_at: now,
          });
          return 2;
        }
        if (before.status !== "pending") return 0;
        const fields = {
          ...archiveFields("pending", now),
          member_archive_provenance: { member_id: memberId, operation_id: operation.operationId },
        };
        transaction.update(ref, fields);
        transaction.create(familyRef.collection("activities").doc(
          deterministicActivityId(operation.operationId, target.markerId),
        ), {
          action: ".memberArchived",
          created_by: "system",
          target_todo_ids: [id],
          before_snapshot: [before],
          after_snapshot: [{ ...before, ...fields }],
          previous_status: "pending",
          created_at: now,
        });
        return 2;
      },
      now,
      1,
    );
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async () => {}, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");
  return {
    operationId: operation.operationId,
    affectedTodoIds: candidates.map((todo) => todo.id).sort(),
    state: result.state,
    restore,
  };
}
async function restoreMember(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  memberId,
  restoreTodos,
  expectedMemberRevision,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const memberRef = familyRef.collection("members").doc(memberId);
  if (!restoreTodos) {
    return db.runTransaction(async (transaction) => {
      await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
      const memberSnap = await transaction.get(memberRef);
      if (!memberSnap.exists) throw new Error("member_not_found");
      const member = memberSnap.data() || {};
      if (member.deleted_at != null) throw new Error("member_not_archived");
      if (Number(member.revision || 0) === expectedMemberRevision + 1 && member.archived_at == null) {
        return {
          ok: true,
          operationId: `member-restore:${familyId}:${memberId}:${expectedMemberRevision}:member`,
          memberId,
          restoreTodos: false,
          revision: expectedMemberRevision + 1,
          state: "completed",
          replayed: true,
        };
      }
      if (Number(member.revision || 0) !== expectedMemberRevision) throw new Error("stale_member_revision");
      if (member.archived_at == null) throw new Error("member_not_archived");
      const revision = expectedMemberRevision + 1;
      transaction.update(memberRef, {
        archived_at: null,
        archived_by: null,
        deletion_reason: null,
        revision,
        updated_at: now,
      });
      return {
        ok: true,
        operationId: `member-restore:${familyId}:${memberId}:${expectedMemberRevision}:member`,
        memberId,
        restoreTodos: false,
        revision,
        state: "completed",
        replayed: false,
      };
    });
  }

  await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
  });
  const replayOperationId = deterministicOperationId("member-restore", familyId, memberId);
  const replayOperation = await familyRef.collection("lifecycleOperations").doc(replayOperationId).get();
  if (replayOperation.exists && replayOperation.data()?.state === "completed") {
    return {
      ok: true,
      operationId: replayOperationId,
      memberId,
      restoreTodos: true,
      restoredTodoIds: [],
      revision: Number(replayOperation.data()?.revision || expectedMemberRevision + 1),
      state: "completed",
      replayed: true,
    };
  }
  const member = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const memberSnap = await transaction.get(memberRef);
    if (!memberSnap.exists) throw new Error("member_not_found");
    return memberSnap.data() || {};
  });
  if (Number(member.revision || 0) !== expectedMemberRevision) throw new Error("stale_member_revision");
  if (member.archived_at == null || member.deleted_at != null) throw new Error("member_not_archived");

  const candidates = (await queryFamilyTodos(db, familyId, memberId)).filter((todo) => (
    todo.status === "archived"
      && todo.member_archive_provenance?.member_id === memberId
      && ["pending", "done", "skipped"].includes(todo.previous_status)
  ));
  const operation = await createLifecycleOperation(
    databaseId,
    familyId,
    "member-restore",
    candidates.map((todo) => `todo:${todo.id}`),
    {},
    now,
    { subject: memberId, revision: expectedMemberRevision },
  );
  let result;
  do {
    result = await claimLifecycleOperationChunk(
      databaseId,
      familyId,
      operation.operationId,
      "member-restore",
      async (transaction, target) => {
        const id = target.targetId.slice(target.targetId.indexOf(":") + 1);
        const ref = familyRef.collection("todos").doc(id);
        const snap = await transaction.get(ref);
        if (!snap.exists) return 0;
        const before = dataWithId(snap);
        const provenance = before.member_archive_provenance;
        if (before.status !== "archived" || provenance?.member_id !== memberId
          || !["pending", "done", "skipped"].includes(before.previous_status)) return 0;
        const fields = {
          status: before.previous_status,
          archived_at: null,
          archived_by: null,
          deleted_at: null,
          pending_purge_at: null,
          previous_status: null,
          member_archive_provenance: null,
          updated_at: now,
        };
        transaction.update(ref, fields);
        transaction.create(familyRef.collection("activities").doc(
          deterministicActivityId(operation.operationId, target.markerId),
        ), {
          action: ".memberRestored",
          created_by: "system",
          target_todo_ids: [id],
          before_snapshot: [before],
          after_snapshot: [{ ...before, ...fields }],
          previous_status: before.previous_status,
          created_at: now,
          operation_id: operation.operationId,
        });
        return 2;
      },
      now,
      1,
    );
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async (transaction) => {
        const currentSnap = await transaction.get(memberRef);
        if (!currentSnap.exists) throw new Error("member_not_found");
        const current = currentSnap.data() || {};
        if (Number(current.revision || 0) !== expectedMemberRevision) throw new Error("stale_member_revision");
        if (current.archived_at == null || current.deleted_at != null) throw new Error("member_not_archived");
        transaction.update(memberRef, {
          archived_at: null,
          archived_by: null,
          deletion_reason: null,
          revision: expectedMemberRevision + 1,
          updated_at: now,
        });
        transaction.create(familyRef.collection("activities").doc(
          deterministicActivityId(operation.operationId, "member"),
        ), {
          action: ".memberRestored",
          created_by: actorMemberId,
          target_member_ids: [memberId],
          before_snapshot: [{ id: memberId, ...current }],
          after_snapshot: [{ id: memberId, ...current, archived_at: null, archived_by: null, revision: expectedMemberRevision + 1 }],
          created_at: now,
          operation_id: operation.operationId,
        });
      }, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");

  return {
    ok: result.state === "completed",
    operationId: operation.operationId,
    memberId,
    restoreTodos: true,
    restoredTodoIds: candidates.map((todo) => todo.id).sort(),
    revision: expectedMemberRevision + 1,
    state: result.state,
    replayed: result.state === "completed" && member.archived_at == null,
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
    let candidates;
    if (!target.subscription_id) {
      if (target.guide_id) throw new Error("target_not_in_scope");
      candidates = [target];
    } else {
      const scopeSnapshot = await transaction.get(scopedFamilyRef.collection("todos")
        .where("subscription_id", "==", target.subscription_id));
      candidates = scopeSnapshot.docs.map(dataWithId).filter((todo) => todo.status === "pending"
        && todo.subject_member_id === target.subject_member_id);
    }
    const chronological = (a, b) => String(a.window_start || "").localeCompare(String(b.window_start || ""))
      || (normalizeDate(a.created_at)?.getTime() || 0) - (normalizeDate(b.created_at)?.getTime() || 0)
      || a.id.localeCompare(b.id);
    candidates.sort(chronological);
    const targetIndex = candidates.findIndex((todo) => todo.id === targetTodoId);
    if (targetIndex < 0) throw new Error("target_not_in_scope");
    const predecessor = targetIndex > 0 ? candidates[targetIndex - 1] : null;
    const beforeTodos = candidates.slice(targetIndex);
    const activityRef = scopedFamilyRef.collection("activities").doc(
      deterministicActivityId(`chain-${targetTodoId}-${digest(expectedUpdatedAtByTodoId)}`, "commit"),
    );
    const existingActivity = await transaction.get(activityRef);
    if (existingActivity.exists) {
      const receipt = existingActivity.data() || {};
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at || receipt.created_at);
      const snapshots = Array.isArray(receipt.after_snapshot) ? receipt.after_snapshot : [];
      const updatedAt = normalizeDate(receipt.updated_at || snapshots.map((row) => row.updated_at).sort().pop() || receipt.created_at);
      if (receipt.action !== ".todoShifted" || !acknowledgedAt || !updatedAt) throw new Error("invalid_idempotency_receipt");
      return {
        ok: true,
        updatedTodoIds: receipt.target_todo_ids || [],
        updatedTodos: snapshots.map(callableTodoSnapshot),
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
        activityId: activityRef.id,
        replayed: true,
      };
    }
    const result = planChainShiftCommit({
      beforeTodos,
      predecessorTodo: predecessor,
      targetTodoId,
      chainIntent,
      expectedUpdatedAtByTodoId,
      actorMemberId: memberId,
      now,
    });
    if (!result.ok) {
      transaction.create(activityRef, { ...result.activity, family_id: familyId, acknowledged_at: now });
      return result;
    }
    for (const update of result.todoUpdates) {
      transaction.update(scopedFamilyRef.collection("todos").doc(update.id), update.fields);
    }
    const updatedTodos = result.todoUpdates.map((update) => ({ ...update.before, ...update.fields }));
    transaction.create(activityRef, {
      action: ".todoShifted",
      family_id: familyId,
      created_by: memberId,
      target_todo_ids: result.todoUpdates.map((update) => update.id).sort(),
      before_snapshot: beforeTodos,
      after_snapshot: updatedTodos,
      previous_status: null,
      created_at: now,
      acknowledged_at: now,
      updated_at: now,
    });
    return {
      ok: true,
      updatedTodoIds: result.todoUpdates.map((update) => update.id).sort(),

      updatedTodos: updatedTodos.map(callableTodoSnapshot),
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId: activityRef.id,
      replayed: false,
    };
  });
}
async function createCustomTodos(databaseId, uid, payload, now = new Date()) {
  const db = dbFor(databaseId);
  return db.runTransaction(async (transaction) => {
    if (!payload || typeof payload !== "object") throw new Error("invalid_custom_payload");
    const { operationId, title, memberIds = [], subjectKind = "family", windowStart, windowEnd,
      precision = "day", dueAt = null, guideId = null } = payload;
    if (typeof operationId !== "string" || operationId.length < 1 || operationId.length > 128
      || !/^[A-Za-z0-9._:-]+$/.test(operationId)) throw new Error("invalid_operation_id");
    if (typeof title !== "string" || title.trim().length < 1 || title.trim().length > 200) throw new Error("invalid_title");
    if (!["family", "member"].includes(subjectKind) || !Array.isArray(memberIds)
      || (subjectKind === "family" && memberIds.length !== 0)
      || (subjectKind === "member" && (memberIds.length < 1 || memberIds.length > 50))
      || new Set(memberIds).size !== memberIds.length || memberIds.some((id) => typeof id !== "string" || !id)) {
      throw new Error("invalid_subject_members");
    }
    if (guideId != null) throw new Error("custom_guide_forbidden");
    if (!isStrictCivilDate(windowStart) || !isStrictCivilDate(windowEnd) || windowStart > windowEnd) {
      throw new Error("invalid_pinned_window");
    }
    if (!["day", "week", "month"].includes(precision)) throw new Error("invalid_precision");
    const parsedDueAt = dueAt == null ? null : normalizeDate(dueAt);
    if (dueAt != null && !parsedDueAt) throw new Error("invalid_due_at");
    if (parsedDueAt && precision !== "day") throw new Error("due_at_requires_day_precision");
    const userSnap = await transaction.get(db.collection("users").doc(uid));
    if (!userSnap.exists || !userSnap.data()?.family_id) throw new Error("not_family_member");
    const familyId = userSnap.data().family_id;
    const actorMemberId = userSnap.data().member_id;
    const familyRef = db.collection("family").doc(familyId);
    const [familySnap, actorSnap] = await Promise.all([
      transaction.get(familyRef), transaction.get(familyRef.collection("members").doc(actorMemberId)),
    ]);
    const family = familySnap.data() || {};
    const actor = actorSnap.data() || {};
    if (!familySnap.exists || family.deleted_at != null || !family.active_parent_user_ids?.includes(uid)
      || !actorSnap.exists || actor.role !== "parent" || actor.user_id !== uid
      || actor.archived_at != null || actor.deleted_at != null) throw new Error("not_active_parent");
    const memberSnaps = [];
    for (const memberId of memberIds) memberSnaps.push(await transaction.get(familyRef.collection("members").doc(memberId)));
    if (memberSnaps.some((snap) => !snap.exists || snap.data()?.archived_at != null || snap.data()?.deleted_at != null)) {
      throw new Error("invalid_subject_members");
    }
    const activityRef = familyRef.collection("activities").doc(deterministicActivityId(`custom-${operationId}`, "create"));
    const existing = await transaction.get(activityRef);
    if (existing.exists) {
      const receipt = existing.data() || {};
      const snapshots = Array.isArray(receipt.after_snapshot) ? receipt.after_snapshot : [];
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at || receipt.created_at);
      if (receipt.action !== ".todoCreated" || !acknowledgedAt) throw new Error("invalid_idempotency_receipt");
      return { ok: true, createdTodos: snapshots.map(callableTodoSnapshot), updatedAt: acknowledgedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(), activityId: activityRef.id, replayed: true };
    }
    const subjects = subjectKind === "family" ? [null] : memberIds;
    const createdTodos = subjects.map((subjectMemberId) => {
      const id = `custom-${digest({ operationId, subjectMemberId }).slice(0, 40)}`;
      return {
        id, title: title.trim(), subject_kind: subjectKind, subject_member_id: subjectMemberId,
        guide_id: null, subscription_id: null, source_guide_id: null, source_guide_item_id: null,
        guide_version: null, anchor_ref: null, anchor_offset: null, schedule_rule: null,
        shift_intent: { kind: "pinned", start: windowStart, end: windowEnd, precision },
        window_start: windowStart, window_end: windowEnd, precision, due_at: parsedDueAt, status: "pending",
        memo: null, completed_at: null, archived_at: null, archived_by: null, deleted_at: null,
        pending_purge_at: null, previous_status: null, task_type: null, sort_order: Number.MAX_SAFE_INTEGER,
        created_at: now, updated_at: now, updated_by: actorMemberId, completed_by: null,
      };
    });
    for (const todo of createdTodos) transaction.create(familyRef.collection("todos").doc(todo.id), todo);
    transaction.create(activityRef, {
      family_id: familyId, action: ".todoCreated", created_by: actorMemberId,
      target_todo_ids: createdTodos.map((todo) => todo.id), before_snapshot: [], after_snapshot: createdTodos,
      previous_status: null, created_at: now, acknowledged_at: now, updated_at: now, operation_id: operationId,
    });
    return { ok: true, createdTodos: createdTodos.map(callableTodoSnapshot), updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(), activityId: activityRef.id, replayed: false };
  });
}
async function applyCriticalGuideUpgrade(databaseId, guideId, guideData, toVersion, now = new Date(), scope = null) {
  const db = dbFor(databaseId);
  const subscriptionSnapshot = await db.collectionGroup("guideSubscriptions")
    .where("guide_id", "==", guideId)
    .where("guide_version", "<", toVersion)
    .get();
  const scopedSubscriptions = scope?.familyId
    ? subscriptionSnapshot.docs.filter((doc) => {
      const familyRef = doc.ref.parent.parent;
      return familyRef?.id === scope.familyId
        && (!scope.subjectMemberId || doc.data()?.subject_member_id === scope.subjectMemberId);
    })
    : subscriptionSnapshot.docs;
  const familyGroups = new Map();
  for (const subscriptionSnap of scopedSubscriptions) {
    const familyRef = subscriptionSnap.ref.parent.parent;
    if (!familyRef) continue;
    const key = familyRef.id;
    if (!familyGroups.has(key)) familyGroups.set(key, { familyRef, subscriptions: [] });
    familyGroups.get(key).subscriptions.push(dataWithId(subscriptionSnap));
  }

  const results = [];
  for (const { familyRef, subscriptions } of familyGroups.values()) {
    const memberIds = [...new Set(subscriptions.map((row) => row.subject_member_id).filter(Boolean))];
    const [memberSnaps, todoSnapsBySubscription] = await Promise.all([
      Promise.all(memberIds.map((memberId) => familyRef.collection("members").doc(memberId).get())),
      Promise.all(subscriptions.map(async (subscription) => ({
        subscriptionId: subscription.id,
        snapshot: await familyRef.collection("todos").where("subscription_id", "==", subscription.id).get(),
      }))),
    ]);
    const members = memberSnaps.filter((snap) => snap.exists).map(dataWithId);
    const membersById = new Map(members.map((member) => [member.id, member]));
    const subscriptionsById = new Map(subscriptions.map((subscription) => [subscription.id, subscription]));
    const rawTodos = todoSnapsBySubscription.flatMap(({ snapshot }) =>
      snapshot.docs.map((doc) => ({ ref: doc.ref, ...dataWithId(doc) })),
    );
    const rawTodosById = new Map(rawTodos.map((todo) => [todo.id, todo]));
    const todos = rawTodos.map((todo) => {
      const activeValue = subscriptionsById.get(todo.subscription_id)?.active_generation;
      const activeOperation = typeof activeValue === "string" ? activeValue : activeValue?.operation_id;
      const staged = todo.pending_generation;
      return staged?.operation_id === activeOperation && staged?.payload
        ? { ...todo, ...staged.payload }
        : todo;
    });
    const publicationHash = guideData.hash || guideData.guide_hash ||
      digest({ guideId, version: toVersion, items: guideData.items || [] });
    const plan = planCriticalGuideUpgrade({
      subscriptions,
      todos,
      members,
      guide: { id: guideId, ...guideData, hash: publicationHash },
      toVersion,
      now,
    });
    const targetUpdates = plan.todoUpdates.map((update) => {
      const raw = rawTodosById.get(update.id);
      const activeValue = subscriptionsById.get(update.before?.subscription_id)?.active_generation;
      const activeOperation = typeof activeValue === "string" ? activeValue : activeValue?.operation_id;
      if (raw?.pending_generation?.operation_id !== activeOperation ||
          !raw.pending_generation.payload) return update;
      return {
        ...update,
        fields: {
          ...raw.pending_generation.payload,
          generation_operation_id: activeOperation,
          ...update.fields,
        },
      };
    });
    for (const subscription of subscriptions) {
      const memberId = subscription.subject_member_id;
      const member = membersById.get(memberId);
      if (!member) throw new Error("incomplete_guide_anchor");
      const existingItemIds = new Set(
        rawTodos
          .filter((todo) => todo.subscription_id === subscription.id)
          .map((todo) => todo.source_guide_item_id),
      );
      for (const item of guideData.items || []) {
        if (existingItemIds.has(item.id)) continue;
        const id = deterministicTodoId(subscription.id, item.id);
        const payload = canonicalGuideTodo({
          item,
          guideId,
          subscriptionId: subscription.id,
          memberId,
          member,
          approved: { version: toVersion, hash: publicationHash },
          now,
          actorMemberId: "system",
        });
        const payloadHash = digest(payload);
        targetUpdates.push({
          id,
          before: null,
          fields: {
            guide_id: guideId,
            subscription_id: subscription.id,
            source_guide_item_id: item.id,
            subject_member_id: memberId,
            subject_kind: "member",
            pending_generation: {
              operation_id: null,
              version: toVersion,
              hash: payloadHash,
              status: "hidden",
              payload,
            },
            updated_at: now,
            updated_by: "system",
          },
        });
      }
    }
    targetUpdates.sort((left, right) => left.id.localeCompare(right.id));
    const todoTargetIds = targetUpdates.map((row) => row.id);
    const pendingSubscriptionFields = Object.fromEntries(plan.subscriptionUpdates.map((row) => [row.id, {
      ...row.fields,
      pending_upgrade_to: toVersion,
      pending_upgrade_hash: publicationHash,
    }]));
    const targetIds = [...todoTargetIds, ...subscriptions.map((row) => `subscription:${row.id}`)];
    const targetHashes = Object.fromEntries([
      ...targetUpdates.map((row) => [row.id, row.fields.pending_generation.hash]),
      ...subscriptions.map((row) => [`subscription:${row.id}`, pendingSubscriptionFields[row.id].pending_generation.hash]),
    ]);
    if (!targetIds.length) continue;
    const operation = await createLifecycleOperation(
      databaseId,
      familyRef.id,
      `guide-upgrade-${guideId}-${toVersion}`,
      targetIds,
      targetHashes,
      now,
      {
        subject: guideId,
        guideVersion: toVersion,
        publicationHash,
        payloadHash: digest(targetHashes),
      },
    );
    const operationRef = familyRef.collection("lifecycleOperations").doc(operation.operationId);
    await operationRef.set({
      guide_id: guideId,
      to_version: toVersion,
      subscription_ids: subscriptions.map((row) => row.id).sort(),
      target_hashes: targetHashes,
    }, { merge: true });

    let chunk;
    do {
      chunk = await claimLifecycleOperationChunk(databaseId, familyRef.id, operation.operationId, "guide-upgrade", async (transaction, target, familyRoot) => {
        if (target.targetId.startsWith("subscription:")) {
          const subscriptionId = target.targetId.slice("subscription:".length);
          transaction.update(familyRoot.collection("guideSubscriptions").doc(subscriptionId), { ...pendingSubscriptionFields[subscriptionId], pending_generation: { ...pendingSubscriptionFields[subscriptionId].pending_generation, operation_id: operation.operationId } });
          return 1;
        }
        const update = targetUpdates.find((row) => row.id === target.targetId);
        if (!update) throw new Error("guide_target_missing");
        transaction.set(
          familyRoot.collection("todos").doc(update.id),
          {
            ...update.fields,
            pending_generation: {
              ...update.fields.pending_generation,
              operation_id: operation.operationId,
            },
          },
          { merge: true },
        );
        return 1;
      }, now);
    } while (chunk.state !== "finalizing" && chunk.state !== "completed" && chunk.state !== "failedPermanent" && chunk.reason !== "marker_mismatch");

    if (chunk.state === "finalizing") {
      results.push(await finalizeLifecycleOperation(databaseId, familyRef.id, operation.operationId, async (transaction, familyRoot, op) => {
        const activeGeneration = {
          operation_id: operation.operationId,
          version: toVersion,
          hash: publicationHash,
        };
        const subscriptionIds = op.subscription_ids || [];
        const cursor = Number(op.finalize_cursor || 0);
        const entries = [
          ...subscriptionIds.map((subscriptionId) => ({ kind: "subscription", id: subscriptionId })),
          ...targetUpdates.map((update) => ({ kind: "todo", id: update.id })),
        ];
        const page = entries.slice(cursor, cursor + MAX_WRITES - 2);
        for (const entry of page) {
          if (entry.kind === "subscription") {
            transaction.update(familyRoot.collection("guideSubscriptions").doc(entry.id), {
              active_generation: activeGeneration,
              active: true,
              guide_version: toVersion,
              guide_hash: publicationHash,
              pending_generation: null,
              pending_upgrade_to: null,
              pending_upgrade_hash: null,
              updated_at: now,
            });
            continue;
          }
          const update = targetUpdates.find((candidate) => candidate.id === entry.id);
          if (!update) continue;
          const payload = update.fields.pending_generation?.payload;
          if (payload) {
            transaction.set(familyRoot.collection("todos").doc(update.id), {
              ...payload,
              generation_operation_id: operation.operationId,
              pending_generation: null,
              updated_at: now,
            }, { merge: true });
          }
        }
        if (cursor === 0) {
          const activityId = deterministicActivityId(operation.operationId, "finalize");
          transaction.create(familyRoot.collection("activities").doc(activityId), {
            action: ".guideUpgradeApplied",
            created_by: "system",
            target_todo_ids: targetUpdates.map((update) => update.id).sort(),
            previous_status: null,
            before_snapshot: targetUpdates.filter((update) => update.before).map((update) => update.before),
            after_snapshot: targetUpdates.map((update) => ({
              ...(update.before || {}),
              ...(update.fields.pending_generation.payload || {}),
            })),
            created_at: now,
            acknowledged_at: now,
          });
        }
        const nextCursor = cursor + page.length;
        return nextCursor < entries.length ? { done: false, nextCursor } : undefined;
      }, now));
    } else {
      results.push({ operationId: operation.operationId, state: chunk.state, retryable: true });
    }
  }
  return { ok: true, results, updatedAt: now.toISOString(), acknowledgedAt: now.toISOString() };
}

async function upgradeGuide(databaseId, { uid, familyId, actorMemberId, guideId, subjectMemberId, toVersion, expectedSubscriptionUpdatedAt }, now = new Date()) {
  const db = dbFor(databaseId);
  const guideRef = db.collection("guides").doc(guideId);
  const subscriptionRef = db.collection("family").doc(familyId).collection("guideSubscriptions").doc(
    deterministicSubscriptionId(guideId, subjectMemberId),
  );
  const checked = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [guideSnap, memberSnap, subscriptionSnap] = await Promise.all([
      transaction.get(guideRef),
      transaction.get(db.collection("family").doc(familyId).collection("members").doc(subjectMemberId)),
      transaction.get(subscriptionRef),
    ]);
    if (!guideSnap.exists) throw new Error("guide_not_found");
    if (!memberSnap.exists || memberSnap.data()?.role !== "child" || memberSnap.data()?.deleted_at != null) {
      throw new Error("member_not_found");
    }
    if (!subscriptionSnap.exists) throw new Error("subscription_not_found");
    const subscription = subscriptionSnap.data() || {};
    const expected = normalizeDate(expectedSubscriptionUpdatedAt);
    const actual = normalizeDate(subscription.updated_at);
    if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    const approved = approvedGuideVersion(guideSnap.data() || {});
    if (Number(toVersion) !== approved.version || !approved.hash) throw new Error("guide_version_not_approved");
    if (subscription.guide_id !== guideId || subscription.subject_member_id !== subjectMemberId) {
      throw new Error("subscription_scope_mismatch");
    }
    return { guide: guideSnap.data() || {}, subscription };
  });
  const current = checked.subscription;
  const active = current.active_generation;
  if (Number(current.guide_version) === Number(toVersion)
    && current.guide_hash === (checked.guide.active_hash || checked.guide.hash || checked.guide.guide_hash)
    && active?.operation_id) {
    return {
      ok: true,
      operationId: active.operation_id,
      idempotent: true,
      subscriptionId: subscriptionRef.id,
      updatedAt: normalizeDate(current.updated_at)?.toISOString(),
      acknowledgedAt: normalizeDate(current.updated_at)?.toISOString(),
    };
  }
  return applyCriticalGuideUpgrade(
    databaseId,
    guideId,
    checked.guide,
    Number(toVersion),
    now,
    { familyId, subjectMemberId },
  );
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
async function transitionTodoStatus(databaseId, uid, familyId, actorMemberId, todoId, targetStatus, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(
    `status:${familyId}:${todoId}:${expected.toISOString()}:${actorMemberId}`,
    targetStatus,
  );
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snapshot, activitySnap] = await Promise.all([
      transaction.get(ref),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: targetStatus === "done" ? ".todoDone" : ".todoUndone",
        todoId,
        status: targetStatus,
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
      updated_at: now,
      updated_by: actorMemberId,
    };
    const before = dataWithId(snapshot);
    const after = { id: todoId, ...todo, ...fields };
    transaction.update(ref, fields);
    transaction.create(activityRef, {
      action: targetStatus === "done" ? ".todoDone" : ".todoUndone",
      family_id: familyId,
      created_by: actorMemberId,
      target_todo_ids: [todoId],
      before_snapshot: [before],
      after_snapshot: [after],
      previous_status: todo.status,
      created_at: now,
      acknowledged_at: now,
    });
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
async function archiveTodo(databaseId, uid, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(
    `archive:${familyId}:${todoId}:${expected.toISOString()}:${actorMemberId}`,
    "archive",
  );
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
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
    transaction.create(activityRef, {
      family_id: familyId,
      action: ".todoArchived",
      created_by: actorMemberId,
      target_todo_ids: [todoId],
      before_snapshot: [todo],
      after_snapshot: [{ ...todo, ...fields }],
      previous_status: todo.status,
      created_at: now,
      acknowledged_at: now,
    });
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

async function restoreTodo(databaseId, uid, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(
    `restore:${familyId}:${todoId}:${expected.toISOString()}:${actorMemberId}`,
    "restore",
  );
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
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
    transaction.create(activityRef, {
      family_id: familyId,
      action: ".todoRestored",
      created_by: actorMemberId,
      target_todo_ids: [todoId],
      before_snapshot: [todo],
      after_snapshot: [{ ...todo, ...fields }],
      previous_status: "archived",
      created_at: now,
      acknowledged_at: now,
    });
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

async function hardDeleteExpiredTodo(databaseId, uid, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const expected = new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!isExpiredArchivedTodo(todo, now)) throw new Error("todo_not_expired");
    const activities = await transaction.get(familyRef.collection("activities").where("target_todo_ids", "array-contains", todoId).limit(MAX_WRITES - 1));
    if (activities.size >= MAX_WRITES - 1) throw new Error("too_many_activity_references");
    transaction.delete(todoRef);
    activities.docs.forEach((activity) => transaction.delete(activity.ref));
    return { ok: true, todoId, deletedActivityCount: activities.size };
  });
}

function deterministicSubscriptionId(guideId, memberId) {
  if (typeof guideId !== "string" || typeof memberId !== "string" || !guideId || !memberId || guideId.includes("/") || memberId.includes("/")) {
    throw new Error("invalid_subscription_id");
  }
  return `${guideId}__${memberId}`;
}
function deterministicTodoId(subscriptionId, itemId) {
  if (typeof subscriptionId !== "string" || typeof itemId !== "string" || !subscriptionId || !itemId || itemId.includes("/")) throw new Error("invalid_todo_id");
  return `${subscriptionId}__${itemId}`;
}
function approvedGuideVersion(guide) {
  const version = Number(guide.active_version ?? guide.version ?? guide.guide_version ?? 0);
  if (!Number.isInteger(version) || version < 1) throw new Error("guide_not_approved");
  return { version, hash: guide.active_hash ?? guide.hash ?? guide.guide_hash ?? null };
}
function canonicalGuideTodo({ item, guideId, subscriptionId, memberId, member, approved, now, actorMemberId }) {
  const scheduleRule = item.schedule_rule || item.scheduleRule;
  if (!item.id || !scheduleRule) throw new Error("guide_item_incomplete");
  const anchorKind = item.anchor_ref?.kind || item.anchor_kind || "birth_date";
  const anchorDate = resolveMemberAnchorDate(member, anchorKind, memberId);
  if (!anchorDate) throw new Error("member_anchor_missing");
  const window = resolveWindow(anchorDate, scheduleRule, 0);
  const actor = actorMemberId || "system";
  return {
    guide_id: guideId, source_guide_id: guideId, subscription_id: subscriptionId,
    source_guide_item_id: item.id, subject_member_id: memberId, subject_kind: "member",
    title: item.title || "", task_type: item.task_type ?? item.taskType ?? null,
    schedule_rule: scheduleRule,
    sort_order: Number(item.sort_order ?? item.sortOrder ?? 0),
    window_start: window.window_start, window_end: window.window_end, precision: window.precision,
    shift_intent: { kind: "none" },
    anchor_ref: { kind: anchorKind, owner_member_id: memberId },
    anchor_offset: Object.keys(item.anchor_offset || {}).length ? item.anchor_offset : null,
    guide_version: approved.version,
    status: "pending", created_at: now, updated_at: now, updated_by: actor,
  };
}
async function subscribeGuideInChunks(databaseId, args, guide, now = new Date()) {
  const { uid, familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId } = args;
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const subscriptionId = deterministicSubscriptionId(guideId, subjectMemberId);
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const approved = approvedGuideVersion(guide);
  if (guide.generation_complete !== true) throw new Error("guide_generation_incomplete");
  const publicationHash = approved.hash || digest({ guideId, version: approved.version, items: guide.items || [] });
  const [memberSnap, existingSubscriptionSnap] = await Promise.all([
    familyRef.collection("members").doc(subjectMemberId).get(),
    subscriptionRef.get(),
  ]);
  if (!memberSnap.exists || memberSnap.data()?.deleted_at != null) throw new Error("member_not_found");
  const member = dataWithId(memberSnap);
  const existingSubscription = existingSubscriptionSnap.exists ? existingSubscriptionSnap.data() || {} : null;
  const activeValue = existingSubscription?.active_generation;
  const previousActiveOperation = typeof activeValue === "string" ? activeValue : activeValue?.operation_id;
  const activeGuideHash = approved.hash || digest({ guideId, version: approved.version, items: guide.items || [] });
  if (existingSubscription
    && existingSubscription.unsubscribed_at == null
    && existingSubscription.active === true
    && Number(existingSubscription.guide_version) === approved.version
    && existingSubscription.guide_hash === activeGuideHash) {
    if (expectedSubscriptionUpdatedAt != null) {
      const expected = normalizeDate(expectedSubscriptionUpdatedAt);
      const actual = normalizeDate(existingSubscription.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    }
    return {
      subscriptionId,
      created: false,
      idempotent: true,
      todoIds: [],
      updatedAt: normalizeDate(existingSubscription.updated_at)?.toISOString(),
      acknowledgedAt: normalizeDate(existingSubscription.updated_at)?.toISOString(),
    };
  }
  const baseRows = (guide.items || []).map((item) => ({
    id: deterministicTodoId(subscriptionId, item.id),
    itemId: item.id,
    todo: canonicalGuideTodo({
      item,
      guideId,
      subscriptionId,
      memberId: subjectMemberId,
      member,
      approved: { ...approved, hash: publicationHash },
      now,
      actorMemberId,
    }),
  }));
  const existingTodoSnaps = await Promise.all(
    baseRows.map((row) => familyRef.collection("todos").doc(row.id).get()),
  );
  const rows = baseRows.map((row, index) => {
    const snapshot = existingTodoSnaps[index];
    if (!snapshot.exists) {
      const payload = row.todo;
      return { ...row, payload, payloadHash: digest(payload), sourceHash: null };
    }
    const source = snapshot.data() || {};
    const staged = source.pending_generation;
    const projection = staged?.operation_id === previousActiveOperation && staged?.payload
      ? { ...source, ...staged.payload }
      : source;
    const { pending_generation: ignoredPending, ...payload } = projection;
    void ignoredPending;
    return { ...row, payload, payloadHash: digest(payload), sourceHash: digest(source) };
  });
  const subscriptionTarget = `!subscription:${subscriptionId}`;
  const targetIds = [subscriptionTarget, ...rows.map((row) => `todo:${row.id}`)];
  const pendingSubscription = {
    operation_id: null,
    version: approved.version,
    hash: publicationHash,
    status: "hidden",
  };
  const targetHashes = Object.fromEntries([
    [subscriptionTarget, digest(pendingSubscription)],
    ...rows.map((row) => [`todo:${row.id}`, row.payloadHash]),
  ]);
  const createdOperation = await createLifecycleOperation(
    databaseId,
    familyId,
    "guide-subscribe",
    targetIds,
    targetHashes,
    now,
    {
      subject: subscriptionId,
      guideVersion: approved.version,
      publicationHash,
      payloadHash: digest(rows.map((row) => row.payloadHash)),
    },
  );
  await familyRef.collection("lifecycleOperations").doc(createdOperation.operationId).set({
    guide_id: guideId,
    subscription_id: subscriptionId,
    publication_hash: publicationHash,
    todo_ids: rows.map((row) => row.id),
  }, { merge: true });

  let chunk;
  do {
    chunk = await claimLifecycleOperationChunk(
      databaseId,
      familyId,
      createdOperation.operationId,
      actorMemberId,
      async (transaction, target, familyRoot) => {
        await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
        const currentMember = await transaction.get(familyRoot.collection("members").doc(subjectMemberId));
        if (!currentMember.exists || currentMember.data()?.deleted_at != null) throw new Error("member_not_found");
        if (target.targetId === subscriptionTarget) {
          const current = await transaction.get(subscriptionRef);
          const currentData = current.exists ? current.data() || {} : null;
          if (expectedSubscriptionUpdatedAt != null) {
            const expected = normalizeDate(expectedSubscriptionUpdatedAt);
            const actual = normalizeDate(currentData?.updated_at);
            if (!expected || !actual || expected.getTime() !== actual.getTime()) {
              throw new Error("stale_subscription_updated_at");
            }
          }
          if (digest(currentData) !== digest(existingSubscription)) throw new Error("stale_subscription");
          transaction.set(subscriptionRef, {
            guide_id: guideId,
            subject_kind: "member",
            subject_member_id: subjectMemberId,
            guide_version: approved.version,
            guide_hash: publicationHash,
            subscribed_at: currentData?.subscribed_at || now,
            subscribed_by: actorMemberId || "system",
            started_at: currentData?.started_at || now,
            anchor_ref: {
              owner_member_id: subjectMemberId,
              kind: "birth_date",
            },
            active: false,
            unsubscribed_at: null,
            pending_generation: {
              ...pendingSubscription,
              operation_id: createdOperation.operationId,
            },
            updated_at: now,
            revision: Number(currentData?.revision || 0) + 1,
          }, { merge: true });
          return 1;
        }

        const todoId = target.targetId.slice("todo:".length);
        const row = rows.find((candidate) => candidate.id === todoId);
        if (!row) throw new Error("guide_target_missing");
        const ref = familyRoot.collection("todos").doc(todoId);
        const current = await transaction.get(ref);
        if ((current.exists ? digest(current.data() || {}) : null) !== row.sourceHash) {
          throw new Error("stale_guide_todo");
        }
        transaction.set(ref, {
          guide_id: guideId,
          subscription_id: subscriptionId,
          source_guide_item_id: row.itemId,
          subject_member_id: subjectMemberId,
          subject_kind: "member",
          pending_generation: {
            operation_id: createdOperation.operationId,
            version: approved.version,
            hash: row.payloadHash,
            status: "hidden",
            payload: row.payload,
          },
          updated_at: now,
        }, { merge: true });
        return 1;
      },
      now,
      1,
    );
  } while (!["finalizing", "completed", "failedPermanent"].includes(chunk.state));

  if (chunk.state === "finalizing") {
    const finalized = await finalizeLifecycleOperation(
      databaseId,
      familyId,
      createdOperation.operationId,
      async (transaction, familyRoot, operation) => {
        const pointer = {
          operation_id: operation.operationId,
          version: approved.version,
          hash: publicationHash,
        };
        const cursor = Number(operation.finalize_cursor || 0);
        const todoIds = operation.todo_ids || rows.map((row) => row.id);
        const page = todoIds.slice(cursor, cursor + MAX_WRITES - 3);
        if (cursor === 0) {
          transaction.update(subscriptionRef, {
            active_generation: pointer,
            active: true,
            pending_generation: null,
            guide_version: approved.version,
            guide_hash: publicationHash,
            updated_at: now,
          });
          transaction.create(
            familyRoot.collection("activities").doc(deterministicActivityId(operation.operationId, "finalize")),
            {
              action: ".subscriptionSubscribed",
              created_by: actorMemberId || "system",
              target_todo_ids: rows.map((row) => row.id).sort(),
              before_snapshot: [],
              after_snapshot: [],
              previous_status: null,
              created_at: now,
              acknowledged_at: now,
            },
          );
        }
        for (const todoId of page) {
          const row = rows.find((candidate) => candidate.id === todoId);
          if (!row) continue;
          transaction.set(familyRoot.collection("todos").doc(todoId), {
            ...row.payload,
            generation_operation_id: operation.operationId,
            pending_generation: null,
            updated_at: now,
          }, { merge: true });
        }
        const nextCursor = cursor + page.length;
        return nextCursor < todoIds.length ? { done: false, nextCursor } : undefined;
      },
      now,
    );
    return {
      ...finalized,
      operationId: createdOperation.operationId,
      subscriptionId,
      todoIds: rows.map((row) => row.id),
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
    };
  }
  return {
    operationId: createdOperation.operationId,
    subscriptionId,
    created: !existingSubscription || existingSubscription.unsubscribed_at != null,
    todoIds: rows.map((row) => row.id),
    state: chunk.state,
    updatedAt: now.toISOString(),
    acknowledgedAt: now.toISOString(),
  };
}
async function subscribeGuide(databaseId, { uid, familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId }, now = new Date()) {
  const db = dbFor(databaseId);
  const guidePreview = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const snapshot = await transaction.get(db.collection("guides").doc(guideId));
    if (!snapshot.exists) throw new Error("guide_not_found");
    return snapshot.data() || {};
  });
  if (guidePreview.generation_complete !== true) throw new Error("guide_generation_incomplete");
  if (Array.isArray(guidePreview.items) && guidePreview.items.length > 120) {
    return subscribeGuideInChunks(
      databaseId,
      { uid, familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId },
      guidePreview,
      now,
    );
  }
  const familyRef = db.collection("family").doc(familyId);
  const guideRef = db.collection("guides").doc(guideId);
  const subscriptionId = deterministicSubscriptionId(guideId, subjectMemberId);
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [familySnap, memberSnap, guideSnap, subscriptionSnap] = await Promise.all([
      transaction.get(familyRef), transaction.get(familyRef.collection("members").doc(subjectMemberId)), transaction.get(guideRef), transaction.get(subscriptionRef),
    ]);
    if (!familySnap.exists || familySnap.data()?.deleted_at != null) throw new Error("family_not_found");
    if (!memberSnap.exists || memberSnap.data()?.deleted_at != null) throw new Error("member_not_found");
    if (!guideSnap.exists) throw new Error("guide_not_found");
    const guide = guideSnap.data() || {};
    const approved = approvedGuideVersion(guide);
    if (guide.generation_complete !== true) throw new Error("guide_generation_incomplete");
    const publicationHash = approved.hash || digest({ guideId, version: approved.version, items: guide.items || [] });
    const member = dataWithId(memberSnap);
    const existing = subscriptionSnap.exists ? subscriptionSnap.data() : null;
    if (expectedSubscriptionUpdatedAt != null) {
      const expected = normalizeDate(expectedSubscriptionUpdatedAt);
      const actual = normalizeDate(existing?.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    }
    if (existing
      && existing.unsubscribed_at == null
      && existing.active === true
      && Number(existing.guide_version) === approved.version
      && existing.guide_hash === publicationHash) {
      const missing = [];
      for (const item of (guide.items || [])) {
        const todoId = deterministicTodoId(subscriptionId, item.id);
        const todoRef = familyRef.collection("todos").doc(todoId);
        const todoSnap = await transaction.get(todoRef);
        if (!todoSnap.exists) missing.push({ item, todoRef });
      }
      const todos = missing.map(({ item }) => ({ item, todo: canonicalGuideTodo({ item, guideId, subscriptionId, memberId: subjectMemberId, member, approved: { ...approved, hash: publicationHash }, now, actorMemberId }) }));
      for (const row of todos) transaction.set(familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, row.item.id)), row.todo, { merge: true });
      return {
        subscriptionId,
        created: false,
        todoIds: todos.map((row) => deterministicTodoId(subscriptionId, row.item.id)),
        updatedAt: normalizeDate(existing.updated_at)?.toISOString(),
        acknowledgedAt: normalizeDate(existing.updated_at)?.toISOString(),
      };
    }
    const subscription = {
      guide_id: guideId, subject_kind: "member", subject_member_id: subjectMemberId, guide_version: approved.version, guide_hash: publicationHash,
      subscribed_at: now, subscribed_by: actorMemberId || "system", started_at: now,
      anchor_ref: { owner_member_id: subjectMemberId, kind: "birth_date" },
      active: true, unsubscribed_at: null, updated_at: now, revision: Number(existing?.revision || 0) + 1,
    };
    const rows = (guide.items || []).map((item) => ({ item, todo: canonicalGuideTodo({ item, guideId, subscriptionId, memberId: subjectMemberId, member, approved: { ...approved, hash: publicationHash }, now, actorMemberId }) }));
    transaction.set(subscriptionRef, subscription);
    for (const row of rows) transaction.set(familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, row.item.id)), row.todo, { merge: true });
    transaction.create(familyRef.collection("activities").doc(`subscriptionSubscribed-${subscriptionId}-${subscription.revision}`), {
      action: ".subscriptionSubscribed", created_by: actorMemberId || "system", target_todo_ids: rows.map((row) => deterministicTodoId(subscriptionId, row.item.id)).sort(),
      before_snapshot: [], after_snapshot: rows.map((row) => row.todo), created_at: now, previous_status: null,
    });
    return {
      subscriptionId,
      created: true,
      todoIds: rows.map((row) => deterministicTodoId(subscriptionId, row.item.id)),
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
    };
  });
}
async function resubscribeGuide(databaseId, args, now = new Date()) {
  return subscribeGuide(databaseId, args, now);
}
async function unsubscribeGuide(databaseId, { uid, familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId }, now = new Date()) {
  const db = dbFor(databaseId);
  const id = deterministicSubscriptionId(guideId, subjectMemberId);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("guideSubscriptions").doc(id);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const snap = await transaction.get(ref);
    if (!snap.exists) throw new Error("subscription_not_found");
    const current = snap.data() || {};
    if (expectedSubscriptionUpdatedAt != null) {
      const expected = normalizeDate(expectedSubscriptionUpdatedAt);
      const actual = normalizeDate(current.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    }
    const currentRevision = Number(current.revision || 0);
    const activityId = `subscriptionUnsubscribed-${id}-${currentRevision}`;
    const activityRef = familyRef.collection("activities").doc(activityId);
    const activitySnap = await transaction.get(activityRef);
    if (current.active === false && current.unsubscribed_at != null) {
      const receipt = activitySnap.exists ? activitySnap.data() || {} : {};
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at);
      const updatedAt = normalizeDate(receipt.updated_at);
      if (!activitySnap.exists
        || receipt.action !== ".subscriptionUnsubscribed"
        || receipt.subscription_id !== id
        || Number(receipt.revision) !== currentRevision
        || !acknowledgedAt
        || !updatedAt) {
        throw new Error("invalid_idempotency_receipt");
      }
      return {
        subscriptionId: id,
        unsubscribed: true,
        revision: currentRevision,
        idempotent: true,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
      };
    }
    const revision = currentRevision + 1;
    transaction.update(ref, { active: false, unsubscribed_at: now, unsubscribed_by: actorMemberId || "system", updated_at: now, revision });
    const nextActivityId = `subscriptionUnsubscribed-${id}-${revision}`;
    const nextActivityRef = familyRef.collection("activities").doc(nextActivityId);
    transaction.create(nextActivityRef, {
      action: ".subscriptionUnsubscribed", created_by: actorMemberId || "system", subscription_id: id,
      target_todo_ids: [], previous_status: null, created_at: now, revision,
      acknowledged_at: now, updated_at: now,
    });
    return {
      subscriptionId: id,
      unsubscribed: true,
      revision,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
    };
  });
}
async function planMigrationForFamily(databaseId, familyId, collection, now = new Date()) {
  const db = dbFor(databaseId);
  const snapshot = await db.collection("family").doc(familyId).collection(collection).get();
  return planMigration({ collection, documents: snapshot.docs.map(dataWithId), now });
}
async function migrateFamilyDocuments(databaseId, familyId, collection, now = new Date(), limit = 199) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const checkpointRef = familyRef.collection("migrationOperations").doc(collection);
  const pageSize = Math.min(199, Math.max(1, Number.isInteger(limit) ? limit : 199));
  const checkpointSnap = await checkpointRef.get();
  const checkpoint = checkpointSnap.data() || {};
  let query = familyRef.collection(collection).orderBy("__name__").limit(pageSize);
  if (checkpoint.cursor) query = query.startAfter(checkpoint.cursor);
  const snapshot = await query.get();
  const plan = planMigration({ collection, documents: snapshot.docs.map(dataWithId), now, runId: checkpoint.runId || null });
  const counters = { scanned: 0, migrated: 0, skippedAlreadyMarked: 0, conflictSkip: 0, quarantined: 0 };
  let writes = 0;
  await db.runTransaction(async (transaction) => {
    const markerSnaps = await Promise.all(plan.rows.map((row) => transaction.get(familyRef.collection("migrationMarkers").doc(row.markerId))));
    const documentSnaps = await Promise.all(plan.rows.map((row) => transaction.get(familyRef.collection(collection).doc(row.documentId))));
    for (let index = 0; index < plan.rows.length; index += 1) {
      const row = plan.rows[index]; const marker = markerSnaps[index]; const document = documentSnaps[index];
      counters.scanned += 1;
      if (marker.exists && marker.data()?.sourceHash === row.sourceHash) { counters.skippedAlreadyMarked += 1; continue; }
      if (!document.exists || digest(dataWithId(document)) !== row.sourceHash) { counters.conflictSkip += 1; continue; }
      if (writes + 2 > MAX_WRITES - 1) { counters.conflictSkip += 1; continue; }
      if (row.status === "noop") {
        transaction.set(familyRef.collection("migrationMarkers").doc(row.markerId), { ...row.marker, status: "complete", migratedHash: row.sourceHash, checkpoint: row.checkpoint, updated_at: now });
        counters.skippedAlreadyMarked += 1;
        writes += 1;
        continue;
      }
      if (row.status === "planned") {
        transaction.update(document.ref, { ...row.fields, updated_at: now });
        transaction.set(familyRef.collection("migrationMarkers").doc(row.markerId), { ...row.marker, status: "complete", migratedHash: row.migratedHash, checkpoint: row.checkpoint, updated_at: now });
        counters.migrated += 1; writes += 2;
      } else if (row.status === "quarantine") {
        transaction.set(familyRef.collection("migrationQuarantine").doc(row.markerId), { ...row, path: row.quarantinePath, server_only: true, updated_at: now });
        transaction.set(familyRef.collection("migrationMarkers").doc(row.markerId), { ...row.marker, status: "quarantined", checkpoint: row.checkpoint, updated_at: now });
        counters.quarantined += 1; writes += 2;
      }
    }
    const next = plan.rows.at(-1)?.documentId || checkpoint.cursor || null;
    const total = Object.fromEntries(Object.keys(counters).map((key) => [key, (checkpoint.counters?.[key] || 0) + counters[key]]));
    transaction.set(checkpointRef, { migration: MIGRATION_VERSION, schema: MIGRATION_VERSION, phase: plan.rows.length < pageSize ? "complete" : "running", cursor: next, scanned: total.scanned, migrated: total.migrated, skippedAlreadyMarked: total.skippedAlreadyMarked, conflictSkip: total.conflictSkip, quarantined: total.quarantined, counters: total, lease: null, runId: checkpoint.runId || digest({ familyId, collection, now: now.toISOString() }).slice(0, 16), updated_at: now }, { merge: true });
    writes += 1;
  });
  return { ...counters, writes, checkpoint: plan.checkpoint };
}
async function createLifecycleOperation(databaseId, familyId, type, targetIds, targetHashes = {}, now = new Date(), identity = {}) {
  const db = dbFor(databaseId);
  const operationId = deterministicOperationId(type, familyId, identity.subject || targetIds, identity.guideVersion || null, identity.publicationHash || null, identity.payloadHash || null);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("lifecycleOperations").doc(operationId);
  const manifest = operationManifest({ operationId, type, targets: targetIds, targetHashes, createdAt: now, revision: identity.revision || null, payloadHash: identity.payloadHash || null });
  const existingSnap = await ref.get();
  if (existingSnap.exists) {
    const existing = existingSnap.data() || {};
    if (existing.targetCount !== manifest.targetCount || existing.manifestDigest !== manifest.manifestDigest || existing.payloadHash !== manifest.payloadHash) throw new Error("operation_identity_mismatch");
  }
  const rows = targetRows({ operationId, targets: targetIds, targetHashes });
  const items = familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items");
  for (let offset = 0; offset < rows.length; offset += MAX_WRITES) {
    const batch = db.batch();
    rows.slice(offset, offset + MAX_WRITES).forEach((row) => batch.set(items.doc(targetOrdinal(row.ordinal)), row));
    await batch.commit();
  }
  await db.runTransaction(async (transaction) => {
    const snap = await transaction.get(ref);
    if (snap.exists) {
      const existing = snap.data() || {};
      if (existing.targetCount !== manifest.targetCount || existing.manifestDigest !== manifest.manifestDigest || existing.payloadHash !== manifest.payloadHash) throw new Error("operation_identity_mismatch");
      return;
    }
    transaction.create(ref, { ...manifest, state: "prepared" });
  });
  return { operationId, manifest: { ...manifest, state: "prepared" } };
}
async function claimLifecycleOperationChunk(
  databaseId,
  familyId,
  operationId,
  owner,
  targetEffect,
  now = new Date(),
  maximumTargets = null,
) {
  const db = dbFor(databaseId); const familyRef = db.collection("family").doc(familyId); const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(opRef); if (!opSnap.exists) throw new Error("operation_not_found");
    const operation = opSnap.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent") return { state: operation.state, cursor: operation.cursor || 0, writes: 0 };
    if (operation.lease && operation.lease.owner !== owner && !leaseAvailable(operation.lease, now)) throw new Error("operation_leased");
    const cursor = Number(operation.cursor || 0);
    const capacity = Math.floor((MAX_WRITES - 2) / 3);
    const requested = Math.max(0, Math.min(maximumTargets || capacity, Number(operation.targetCount || 0) - cursor));
    const items = familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items");
    const targetSnap = requested ? await transaction.get(items.orderBy("__name__").startAt(targetOrdinal(cursor)).limit(requested)) : { docs: [] };
    const targets = targetSnap.docs.map((doc) => doc.data());
    const markerRefs = targets.map((target) => familyRef.collection("lifecycleMarkers").doc(target.markerId));
    const markerSnaps = await Promise.all(markerRefs.map((ref) => transaction.get(ref)));
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index]; const marker = markerSnaps[index];
      if (marker.exists && marker.data()?.status === "complete" && marker.data()?.hash !== (target.hash || null)) {
        transaction.update(opRef, { state: "failedPermanent", failure: { reason: "marker_mismatch", targetId: target.targetId }, lease: null, updatedAt: now });
        return { state: "failedPermanent", reason: "marker_mismatch", cursor, writes: 1 };
      }
    }
    const stagedWrites = [];
    const stagedTransaction = {
      get: (...args) => transaction.get(...args),
      getAll: (...args) => transaction.getAll(...args),
      create: (...args) => stagedWrites.push({ method: "create", args }),
      set: (...args) => stagedWrites.push({ method: "set", args }),
      update: (...args) => stagedWrites.push({ method: "update", args }),
      delete: (...args) => stagedWrites.push({ method: "delete", args }),
    };
    let writes = 1; let effects = 0; let markers = 0; let skipped = 0;
    const effectWritesByTarget = await Promise.all(targets.map(async (target, index) => {
      const marker = markerSnaps[index];
      if (marker.exists && marker.data()?.status === "complete") return null;
      return Number((await targetEffect(stagedTransaction, target, familyRef)) ?? 1);
    }));
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index]; const markerRef = markerRefs[index];
      const effectWrites = effectWritesByTarget[index];
      if (effectWrites == null) { skipped += 1; continue; }
      stagedWrites.push({ method: "create", args: [markerRef, { operation_id: operationId, target_id: target.targetId, hash: target.hash || null, status: "complete", completed_at: now, effect_writes: effectWrites }] });
      effects += effectWrites; markers += 1; writes += effectWrites + 1;
    }
    for (const write of stagedWrites) transaction[write.method](...write.args);
    const nextCursor = cursor + targets.length;
    const state = nextCursor >= Number(operation.targetCount || 0) ? "finalizing" : "running";
    transaction.update(opRef, { state, cursor: nextCursor, completed_count: nextCursor, target_count: operation.targetCount, lease: null, attempt: Number(operation.attempt || 0), updatedAt: now, failure: null, counters: { ...(operation.counters || {}), completed: nextCursor, skipped: Number(operation.counters?.skipped || 0) + skipped, effects: Number(operation.counters?.effects || 0) + effects, markers: Number(operation.counters?.markers || 0) + markers, writes: Number(operation.counters?.writes || 1) + writes } });
    return { state, cursor: nextCursor, completedCount: nextCursor, writes };
  });
}
async function retryLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  const opRef = db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(opRef);
    if (!snapshot.exists) throw new Error("operation_not_found");
    const operation = snapshot.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent") {
      return { operationId, state: operation.state, attempt: Number(operation.attempt || 0) };
    }
    const attempt = Number(operation.attempt || 0) + 1;
    const failure = { message: String(error?.message || error), attempt, at: now };
    const state = attempt >= 5 ? "failedPermanent" : "running";
    transaction.update(opRef, { state, attempt, failure, lease: null, updatedAt: now });
    return { operationId, state, attempt };
  });
}
async function finalizeLifecycleOperation(databaseId, familyId, operationId, finalizer, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  let result;
  do {
    result = await db.runTransaction(async (transaction) => {
      const opSnap = await transaction.get(opRef);
      if (!opSnap.exists) throw new Error("operation_not_found");
      const operation = opSnap.data();
      if (operation.state === "completed") return { operationId, state: "completed", completedCount: operation.targetCount };
      if (operation.state !== "finalizing" || Number(operation.cursor || 0) !== Number(operation.targetCount || 0)) {
        throw new Error("operation_not_finalizable");
      }
      if (!operation.manifestDigest || operation.counters?.manifestDigest !== operation.manifestDigest
        || Number(operation.counters?.completed || 0) !== Number(operation.targetCount || 0)) {
        throw new Error("operation_counters_unverified");
      }
      const continuation = await finalizer(transaction, familyRef, operation);
      if (continuation && continuation.done === false) {
        transaction.update(opRef, { state: "finalizing", finalize_cursor: continuation.nextCursor, lease: null, updatedAt: now });
        return { operationId, state: "finalizing", cursor: continuation.nextCursor };
      }
      transaction.update(opRef, { state: "completed", lease: null, finalizedAt: now, updatedAt: now });
      return { operationId, state: "completed", completedCount: operation.targetCount };
    });
  } while (result.state === "finalizing");
  return result;
}
async function permanentlyFailLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  await db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId).set({ state: "failedPermanent", lease: null, failure: { message: String(error?.message || error), permanent: true, at: now }, updatedAt: now }, { merge: true });
  return { operationId, state: "failedPermanent" };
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
  cascadeMemberArchive,
  reconcileLegacyTodoAliases,
  validateChainShiftActor,
  createCustomTodos,
  commitChainShift,
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  restoreMember,
  hardDeleteExpiredTodo,
  applyCriticalGuideUpgrade,
  upgradeGuide,
  deterministicSubscriptionId,
  deterministicTodoId,
  subscribeGuide,
  subscribeGuideInChunks,
  resubscribeGuide,
  unsubscribeGuide,
  planMigrationForFamily,
  migrateFamilyDocuments,
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  retryLifecycleOperation,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  approvedGuideVersion,
  serverTimestamp,
};
function validateLifecycleReceipt(receipt, { action, todoId, status }) {
  if (!receipt || receipt.action !== action
    || !Array.isArray(receipt.target_todo_ids)
    || receipt.target_todo_ids.length !== 1
    || receipt.target_todo_ids[0] !== todoId) {
    throw new Error("invalid_idempotency_receipt");
  }
  const after = receipt.after_snapshot?.[0];
  const updatedAt = normalizeDate(after?.updated_at);
  const createdAt = normalizeDate(receipt.created_at);
  if (!after || after.id !== todoId || (status !== undefined && after.status !== status) || !updatedAt || !createdAt) {
    throw new Error("invalid_idempotency_receipt");
  }
  return { after, updatedAt };
}
