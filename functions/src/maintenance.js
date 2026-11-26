const {
  planExpiredTodoPurge,
  planTerminalOperationCleanup,
  TERMINAL_OPERATION_STATES,
} = require("./lifecycle");
const { dbFor, dataWithId } = require("./adapter-core");
const { purgeFamily, markPurgedFamily, recheckPurgedFamilies } = require("./family-purge");

async function purgeExpiredArchivedTodos(databaseId, now = new Date(), limit = 250) {
  const db = dbFor(databaseId);
  const todoSnapshot = await db.collectionGroup("todos")
    .where("status", "==", "archived")
    .where("pending_purge_at", "<=", now)
    .limit(limit)
    .get();

  const todos = todoSnapshot.docs.map(dataWithId);
  const todoRefs = new Map(todoSnapshot.docs.map((doc) => [doc.ref.path, doc.ref]));

  const plan = planExpiredTodoPurge({ todos }, now);

  const batch = db.batch();
  for (const ref of todoRefs.values()) batch.delete(ref);
  if (todoRefs.size) await batch.commit();
  return { todoCount: todoRefs.size, plannedTodoIds: plan.todoIds };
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


// The daily purge of families whose 30-day wait has ended. A failure in one family does not stop the
// others (S3), and each purged family gets a re-check marker for writes that race the purge (D6).
async function purgeExpiredDeletedFamilies(databaseId, now = new Date(), limit = 25) {
  const db = dbFor(databaseId);
  const familySnapshot = await db.collection("family")
    .where("scheduled_hard_delete_at", "<=", now)
    .limit(limit)
    .get();

  const results = [];
  for (const familyDoc of familySnapshot.docs) {
    try {
      const purge = await purgeFamily(db, familyDoc.ref, now);
      if (purge.state === "purged") await markPurgedFamily(db, familyDoc.id, now);
      results.push({
        familyId: familyDoc.id,
        ok: purge.state === "purged",
        reason: purge.reason,
        deletedSubcollectionCount: purge.deletedCount,
        familyDeleted: purge.state === "purged",
      });
    } catch (error) {
      results.push({ familyId: familyDoc.id, ok: false, reason: "purge_failed", errorCode: error?.code || error?.message || "unknown" });
    }
  }
  const recheck = await recheckPurgedFamilies(db, now);
  return {
    familyCount: results.filter((row) => row.ok).length,
    skippedCount: results.filter((row) => !row.ok).length,
    recheckedCount: recheck.recheckedCount,
    results,
  };
}

module.exports = {
  purgeExpiredArchivedTodos,
  purgeExpiredTerminalOperations,
  purgeExpiredDeletedFamilies,
};
