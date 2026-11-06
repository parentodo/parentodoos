const { MAX_WRITES } = require("./lifecycle-operations");
const {
  planExpiredTodoPurge,
  planTerminalOperationCleanup,
  TERMINAL_OPERATION_STATES,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  familyHardDeleteEligibility,
} = require("./lifecycle");
const { dbFor, dataWithId } = require("./adapter-core");
const { createLifecycleOperation } = require("./lifecycle-operations-store");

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
async function purgeExpiredTerminalOperations(databaseId, now = new Date(), batchLimit = 400) {
  const db = dbFor(databaseId);
  const { cutoff, batchLimit: normalizedBatchLimit } = planTerminalOperationCleanup({}, now, batchLimit);
  let deletedCount = 0;
  let chunkCount = 0;

  while (true) {
    let deletedThisPass = 0;
    for (const state of TERMINAL_OPERATION_STATES) {
      const snapshot = await db.collectionGroup("operations")
        .where("state", "==", state)
        .where("updated_at", "<", cutoff)
        .limit(normalizedBatchLimit)
        .get();
      const docsByPath = new Map(snapshot.docs.map((doc) => [doc.ref.path, doc]));
      const plan = planTerminalOperationCleanup({
        operations: snapshot.docs.map((doc) => ({ id: doc.ref.path, ...doc.data() })),
      }, now, normalizedBatchLimit);
      if (!plan.operationIds.length) continue;

      const batch = db.batch();
      for (const operationId of plan.operationIds) {
        batch.delete(docsByPath.get(operationId).ref);
      }
      await batch.commit();
      deletedCount += plan.operationIds.length;
      deletedThisPass += plan.operationIds.length;
      chunkCount += 1;
    }
    if (!deletedThisPass) break;
  }

  return {
    deletedCount,
    chunkCount,
    cutoff: cutoff.toISOString(),
  };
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

module.exports = {
  purgeExpiredArchivedTodos,
  purgeExpiredTerminalOperations,
  purgeExpiredDeletedFamilies,
  clearFamilyUserLinks,
  deleteFamilySubcollectionChunk,
};
