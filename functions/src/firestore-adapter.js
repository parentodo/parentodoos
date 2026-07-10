const {
  deterministicOperationId,
  deterministicActivityId,
  operationManifest,
  operationChunk,
  MAX_WRITES,
  digest,
  leaseAvailable,
} = require("./lifecycle-operations");
const { planMigration, MIGRATION_VERSION } = require("./data-model-migration");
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
      if (!snap.exists) return;
      const before = dataWithId(snap);
      if (isTodo) {
        if (before.status !== "pending") return;
        const fields = { ...archiveFields("pending", now), subscription_id: null };
        transaction.update(ref, fields);
        transaction.create(familyRef.collection("activities").doc(deterministicActivityId(operation.operationId, target.markerId)), { action: ".memberDeleted", created_by: "system", target_todo_ids: [id], before_snapshot: [before], after_snapshot: [{ ...before, ...fields }], previous_status: "pending", created_at: now });
        completedTodoIds.add(id);
        return 2;
      } else {
        if (before.subject_member_id !== memberId) return;
        transaction.update(ref, { subject_member_id: null, member_deleted_at: now, deleted_subscription_snapshot: before, updated_at: now });
        clearedSubscriptionIds.add(id);
        return 1;
      }
    }, now);
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async () => {}, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");
  return { operationId: operation.operationId, archivedTodoIds: [...completedTodoIds].sort(), clearedSubscriptionIds: [...clearedSubscriptionIds].sort(), state: result.state };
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
    if (target.status !== "pending" || !target.subscription_id) throw new Error("target_not_in_scope");
    const scopeSnapshot = await transaction.get(scopedFamilyRef.collection("todos")
      .where("subscription_id", "==", target.subscription_id));
    const candidates = scopeSnapshot.docs.map(dataWithId).filter((todo) => todo.status === "pending"
      && todo.subject_member_id === target.subject_member_id);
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
    const activityRef = scopedFamilyRef.collection("activities").doc(
      deterministicActivityId(`chain-${targetTodoId}-${digest(expectedUpdatedAtByTodoId)}`, "commit"),
    );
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
    const todos = todoSnapsBySubscription.flatMap(({ snapshot }) => snapshot.docs.map((doc) => ({ ref: doc.ref, ...dataWithId(doc) })));
    const plan = planCriticalGuideUpgrade({ subscriptions, todos, members, guide: { id: guideId, ...guideData }, toVersion, now });
    const targetUpdates = plan.todoUpdates;
    const todoTargetIds = targetUpdates.map((row) => row.id);
    const pendingSubscriptionFields = Object.fromEntries(subscriptions.map((row) => [row.id, { pending_generation: { operation_id: null, version: toVersion, hash: guideData.hash || guideData.guide_hash || null, status: "hidden" }, pending_upgrade_to: toVersion, pending_upgrade_hash: guideData.hash || guideData.guide_hash || null, updated_at: now }]));
    const targetIds = [...todoTargetIds, ...subscriptions.map((row) => `subscription:${row.id}`)];
    const targetHashes = Object.fromEntries([
      ...targetUpdates.map((row) => [row.id, digest(row.fields)]),
      ...subscriptions.map((row) => [`subscription:${row.id}`, digest(pendingSubscriptionFields[row.id])]),
    ]);
    if (!targetIds.length) continue;
    const operation = await createLifecycleOperation(databaseId, familyRef.id, `guide-upgrade-${guideId}-${toVersion}`, targetIds, targetHashes, now);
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
        transaction.update(familyRoot.collection("todos").doc(update.id), { ...update.fields, pending_generation: { ...update.fields.pending_generation, operation_id: operation.operationId } });
        return 1;
      }, now);
    } while (chunk.state !== "finalizing" && chunk.state !== "completed" && chunk.state !== "failedPermanent" && chunk.reason !== "marker_mismatch");

    if (chunk.state === "finalizing") {
      results.push(await finalizeLifecycleOperation(databaseId, familyRef.id, operation.operationId, async (transaction, familyRoot, op) => {
        const activeFields = { guide_version: toVersion, guide_hash: guideData.hash || guideData.guide_hash || null, pending_generation: null, pending_guide_version: null, pending_guide_hash: null, active_generation: toVersion, updated_at: now };
        for (const subscriptionId of op.subscription_ids || []) transaction.update(familyRoot.collection("guideSubscriptions").doc(subscriptionId), activeFields);
        const beforeSnapshots = [];
        const afterSnapshots = [];
        for (const update of targetUpdates) {
          const todoRef = familyRoot.collection("todos").doc(update.id);
          const snap = await transaction.get(todoRef);
          if (!snap.exists) continue;
          const before = dataWithId(snap);
          const payload = before.pending_generation?.payload;
          if (!payload) continue;
          const fields = { ...payload, guide_version: toVersion, guide_hash: guideData.hash || guideData.guide_hash || null, pending_generation: null, pending_guide_version: null, pending_guide_hash: null, updated_at: now };
          transaction.update(todoRef, fields);
          beforeSnapshots.push(before);
          afterSnapshots.push({ ...before, ...fields });
        }
        const activityId = deterministicActivityId(operation.operationId, "finalize");
        transaction.create(familyRoot.collection("activities").doc(activityId), { action: ".guideUpgradeApplied", created_by: "system", target_todo_ids: afterSnapshots.map((row) => row.id).sort(), before_snapshot: beforeSnapshots, after_snapshot: afterSnapshots, previous_status: null, created_at: now });
      }, now));
    } else {
      results.push({ operationId: operation.operationId, state: chunk.state, retryable: true });
    }
  }
  return { ok: true, results };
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
  const ref = db.collection("family").doc(familyId).collection("todos").doc(todoId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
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
async function archiveTodo(databaseId, uid, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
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

async function restoreTodo(databaseId, uid, familyId, actorMemberId, todoId, expectedUpdatedAt, now = new Date()) {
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
  return {
    guide_id: guideId, subscription_id: subscriptionId, source_guide_item_id: item.id,
    subject_member_id: memberId, subject_kind: member.role || "member", title: item.title || "",
    task_type: item.task_type ?? item.taskType ?? null, schedule_rule: scheduleRule,
    window_start: window.window_start, window_end: window.window_end, precision: window.precision,
    shift_intent: { kind: "none" }, anchor_ref: { ...(item.anchor_ref || {}), kind: anchorKind, member_id: memberId, owner_member_id: memberId },
    anchor_offset: item.anchor_offset || {}, guide_version: approved.version, guide_hash: approved.hash,
    status: "pending", created_by: actorMemberId || "system", created_at: now, updated_at: now,
  };
}
async function subscribeGuide(databaseId, { uid, familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId }, now = new Date()) {
  const db = dbFor(databaseId);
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
    if (Array.isArray(guide.items) && guide.items.length > 120) {
      throw new Error("guide_generation_requires_operation");
    }
    const approved = approvedGuideVersion(guide);
    const member = dataWithId(memberSnap);
    const existing = subscriptionSnap.exists ? subscriptionSnap.data() : null;
    if (expectedSubscriptionUpdatedAt != null) {
      const expected = normalizeDate(expectedSubscriptionUpdatedAt);
      const actual = normalizeDate(existing?.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    }
    if (existing && existing.unsubscribed_at == null) {
      const missing = [];
      for (const item of (guide.items || [])) {
        const todoId = deterministicTodoId(subscriptionId, item.id);
        const todoRef = familyRef.collection("todos").doc(todoId);
        const todoSnap = await transaction.get(todoRef);
        if (!todoSnap.exists) missing.push({ item, todoRef });
      }
      const todos = missing.map(({ item }) => ({ item, todo: canonicalGuideTodo({ item, guideId, subscriptionId, memberId: subjectMemberId, member, approved, now, actorMemberId }) }));
      for (const row of todos) transaction.set(familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, row.item.id)), row.todo, { merge: true });
      return { subscriptionId, created: false, todoIds: todos.map((row) => deterministicTodoId(subscriptionId, row.item.id)) };
    }
    const subscription = {
      guide_id: guideId, subject_member_id: subjectMemberId, guide_version: approved.version, guide_hash: approved.hash,
      subscribed_at: now, subscribed_by: actorMemberId || "system", started_at: now,
      anchor_ref: { member_id: subjectMemberId, owner_member_id: subjectMemberId, kind: "birth_date" },
      active: true, unsubscribed_at: null, updated_at: now, revision: Number(existing?.revision || 0) + 1,
    };
    const rows = (guide.items || []).map((item) => ({ item, todo: canonicalGuideTodo({ item, guideId, subscriptionId, memberId: subjectMemberId, member, approved, now, actorMemberId }) }));
    transaction.set(subscriptionRef, subscription);
    for (const row of rows) transaction.set(familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, row.item.id)), row.todo, { merge: true });
    transaction.create(familyRef.collection("activities").doc(`subscriptionSubscribed-${subscriptionId}-${subscription.revision}`), {
      action: ".subscriptionSubscribed", created_by: actorMemberId || "system", target_todo_ids: rows.map((row) => deterministicTodoId(subscriptionId, row.item.id)).sort(),
      before_snapshot: [], after_snapshot: rows.map((row) => row.todo), created_at: now, previous_status: null,
    });
    return { subscriptionId, created: true, todoIds: rows.map((row) => deterministicTodoId(subscriptionId, row.item.id)) };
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
    if (current.active === false && current.unsubscribed_at != null) {
      return { subscriptionId: id, unsubscribed: true, revision: currentRevision, idempotent: true };
    }
    const revision = currentRevision + 1;
    transaction.update(ref, { active: false, unsubscribed_at: now, unsubscribed_by: actorMemberId || "system", updated_at: now, revision });
    const activityId = `subscriptionUnsubscribed-${id}-${revision}`;
    transaction.create(familyRef.collection("activities").doc(activityId), {
      action: ".subscriptionUnsubscribed", created_by: actorMemberId || "system", subscription_id: id,
      target_todo_ids: [], previous_status: null, created_at: now, revision,
    });
    return { subscriptionId: id, unsubscribed: true, revision };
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
  const operationId = deterministicOperationId(type, familyId, identity.subject || targetIds, identity.guideVersion || null, identity.publicationHash || null);
  const ref = db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId);
  const manifest = operationManifest({ operationId, type, targets: targetIds, targetHashes, createdAt: now, revision: identity.revision || null, payloadHash: identity.payloadHash || null });
  await db.runTransaction(async (transaction) => { const snap = await transaction.get(ref); if (!snap.exists) transaction.create(ref, manifest); });
  return { operationId, manifest };
}
async function claimLifecycleOperationChunk(databaseId, familyId, operationId, owner, targetEffect, now = new Date()) {
  const db = dbFor(databaseId); const familyRef = db.collection("family").doc(familyId); const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(opRef); if (!opSnap.exists) throw new Error("operation_not_found");
    const operation = opSnap.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent") return { state: operation.state, cursor: operation.cursor || 0, writes: 0 };
    if (operation.lease && operation.lease.owner !== owner && !leaseAvailable(operation.lease, now)) throw new Error("operation_leased");
    const cursor = operation.cursor || 0; const requested = Math.min(Math.floor((MAX_WRITES - 2) / 3), operation.targetManifest.length - cursor);
    const chunk = operationChunk({ manifest: operation, cursor, requested });
    transaction.update(opRef, { state: "running", lease: { owner, acquiredAt: now, expiresAt: new Date(now.getTime() + 60000), recovered: Boolean(operation.lease) }, attempt: Number(operation.attempt || 0) + 1, updatedAt: now });
    let writes = 1;
    for (const target of chunk.targets) {
      const markerRef = familyRef.collection("lifecycleMarkers").doc(target.markerId); const markerSnap = await transaction.get(markerRef);
      if (markerSnap.exists && markerSnap.data()?.status === "complete") {
        if (markerSnap.data()?.hash !== (target.hash || null)) { transaction.update(opRef, { state: "failedPermanent", failure: { reason: "marker_mismatch", targetId: target.targetId }, lease: null, updatedAt: now }); return { state: "failedPermanent", reason: "marker_mismatch", cursor, writes: 1 }; }
        continue;
      }
      const effectWrites = Number(await targetEffect(transaction, target, familyRef) || 1);
      transaction.create(markerRef, { operation_id: operationId, target_id: target.targetId, hash: target.hash || null, status: "complete", completed_at: now, effect_writes: effectWrites });
      writes += effectWrites + 1;
    }
    const state = chunk.complete ? "finalizing" : "generatingTargets";
    transaction.update(opRef, { state, cursor: chunk.nextCursor, completed_count: chunk.nextCursor, target_count: operation.targetCount, lease: null, updatedAt: now, failure: null, counters: { ...(operation.counters || {}), writes: Number(operation.counters?.writes || 1) + writes } });
    return { state, cursor: chunk.nextCursor, completedCount: chunk.nextCursor, writes };
  });
}
async function retryLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  await db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId).set({ state: "running", failure: { message: String(error?.message || error), at: now }, lease: null, updatedAt: now }, { merge: true });
  return { operationId, state: "running" };
}
async function finalizeLifecycleOperation(databaseId, familyId, operationId, finalizer, now = new Date()) {
  const db = dbFor(databaseId); const familyRef = db.collection("family").doc(familyId); const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(opRef); if (!opSnap.exists) throw new Error("operation_not_found");
    const operation = opSnap.data(); if (operation.state !== "finalizing") throw new Error("operation_not_finalizable");
    const manifest = operation.targetManifest || []; const markerSnaps = await Promise.all(manifest.map((row) => transaction.get(familyRef.collection("lifecycleMarkers").doc(row.markerId))));
    for (let index = 0; index < manifest.length; index += 1) { const marker = markerSnaps[index]; const expected = manifest[index]; if (!marker.exists || marker.data()?.status !== "complete" || marker.data()?.hash !== expected.hash) throw new Error("marker_mismatch"); }
    await finalizer(transaction, familyRef, operation);
    transaction.update(opRef, { state: "completed", lease: null, finalizedAt: now, updatedAt: now });
    return { operationId, state: "completed", completedCount: manifest.length };
  });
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
  reconcileLegacyTodoAliases,
  validateChainShiftActor,
  commitChainShift,
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
  applyCriticalGuideUpgrade,
  deterministicSubscriptionId,
  deterministicTodoId,
  subscribeGuide,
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
