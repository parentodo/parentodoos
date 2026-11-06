const {
  deterministicOperationId,
  deterministicActivityId,
} = require("./lifecycle-operations");
const { archiveFields } = require("./lifecycle");
const {
  dbFor,
  dataWithId,
  activityActorFields,
  assertTransactionAuthority,
  queryFamilySubscriptions,
  queryFamilyTodos,
  transitionActivity,
} = require("./adapter-core");
const {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  finalizeLifecycleOperation,
} = require("./lifecycle-operations-store");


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
        transaction.create(
          familyRef.collection("activities").doc(
            deterministicActivityId(operation.operationId, target.markerId)
          ),
          transitionActivity({
            action: ".memberDeleted",
            familyId,
            targetTodoIds: [id],
            before: [before],
            after: [{ ...before, ...fields }],
            previousStatus: "pending",
            now,
            operationId: operation.operationId,
          })
        );
        completedTodoIds.add(id);
        return 2;
      } else {
        if (before.subject_member_id !== memberId) return 0;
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
          transaction.create(
            familyRef.collection("activities").doc(
              deterministicActivityId(operation.operationId, target.markerId)
            ),
            transitionActivity({
              action: ".memberRestored",
              familyId,
              targetTodoIds: [id],
              before: [before],
              after: [{ ...before, ...fields }],
              previousStatus: before.previous_status,
              now,
              operationId: operation.operationId,
            })
          );
          return 2;
        }
        if (before.status !== "pending") return 0;
        const fields = {
          ...archiveFields("pending", now),
          member_archive_provenance: { member_id: memberId, operation_id: operation.operationId },
        };
        transaction.update(ref, fields);
        transaction.create(
          familyRef.collection("activities").doc(
            deterministicActivityId(operation.operationId, target.markerId)
          ),
          transitionActivity({
            action: ".memberArchived",
            familyId,
            targetTodoIds: [id],
            before: [before],
            after: [{ ...before, ...fields }],
            previousStatus: "pending",
            now,
            operationId: operation.operationId,
          })
        );
        return 2;
      },
      now,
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

module.exports = {
  cascadeMemberHardDelete,
  cascadeMemberArchive,
};
