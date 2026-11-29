const logger = require("firebase-functions/logger");
const {
  deterministicOperationId,
} = require("./lifecycle-operations");
const { archiveFields } = require("./lifecycle");
const { restoredWindowFields } = require("./restore-window");
const {
  dbFor,
  dataWithId,
  normalizeDate,
  queryFamilySubscriptions,
  queryFamilyTodos,
} = require("./adapter-core");
const {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  finalizeLifecycleOperation,
} = require("./lifecycle-operations-store");
const deletionHooks = require("./deletion-hooks");

const ARCHIVE_CASCADE_TYPE = "member-archive-cascade";
const MAX_ARCHIVE_CASCADE_RETRIES = 3;

// S0: a family that is gone or due for purge now gets no cascade writes. The 30-day wait before the
// purge is not "due", so a cascade during it still runs.
async function familyPurgeDue(db, familyId, now) {
  const snap = await db.collection("family").doc(familyId).get();
  if (!snap.exists) return true;
  const scheduledAt = normalizeDate(snap.data()?.scheduled_hard_delete_at);
  return scheduledAt != null && scheduledAt.getTime() <= now.getTime();
}

// D3: the archive cascade's identity is the Member plus the archived_at it acts on (the epoch), plus
// the successor number after a failedPermanent run. Operations from before the epoch keep their old ids.
function archiveCascadeSubject(memberId, epoch = null, retry = 0) {
  if (epoch == null) return memberId;
  return retry ? `${memberId}@${epoch}#${retry}` : `${memberId}@${epoch}`;
}
function archiveCascadeOperationId(familyId, memberId, epoch, retry = 0) {
  return deterministicOperationId(ARCHIVE_CASCADE_TYPE, familyId, archiveCascadeSubject(memberId, epoch, retry));
}
archiveCascadeOperationId.subject = archiveCascadeSubject;

async function cascadeMemberHardDelete(databaseId, familyId, memberId, now = new Date()) {
  const db = dbFor(databaseId);
  if (await familyPurgeDue(db, familyId, now)) {
    return { operationId: null, archivedTodoIds: [], clearedSubscriptionIds: [], state: "skipped" };
  }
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
        completedTodoIds.add(id);
        return 1;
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

// #116: the purge deletes lifecycleOperations before the family document, so a drive in a family it is purging finds
// its operation gone; the purge deletes the Todos as well. The purge may run on a later clock than this drive's now.
async function purgeRemovedOperation(db, familyId, now, error) {
  if (error?.message !== "operation_not_found") return false;
  return familyPurgeDue(db, familyId, new Date(Math.max(now.getTime(), Date.now())));
}

// Claims the operation's chunks until it completes or fails permanently. Safe to call on an operation
// another run already started: each chunk is a transaction, and finished targets carry a marker.
async function driveMemberArchiveCascade(databaseId, familyId, memberId, operationId, now, restore = false) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  let result;
  try {
    do {
      result = await claimLifecycleOperationChunk(
        databaseId,
        familyId,
        operationId,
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
              ...(await restoredWindowFields(transaction, familyRef, before)),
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
            return 1;
          }
          if (before.status !== "pending") return 0;
          const fields = {
            ...archiveFields("pending", now),
            member_archive_provenance: { member_id: memberId, operation_id: operationId },
          };
          transaction.update(ref, fields);
          return 1;
        },
        now,
      );
      await deletionHooks.afterStep("archiveCascadeChunk", { databaseId, familyId, memberId, operationId });
      if (result.state === "finalizing") {
        result = await finalizeLifecycleOperation(databaseId, familyId, operationId, async () => {}, now);
        break;
      }
    } while (result.state !== "completed" && result.state !== "failedPermanent");
  } catch (error) {
    if (!(await purgeRemovedOperation(db, familyId, now, error))) throw error;
    logger.info("Member cascade operation removed by the family purge", { familyId, memberId, operationId, restore });
    return { state: "skipped" };
  }
  return result;
}

// D3: an archive operation already under this Member's epoch id acts on this archive. Its creator (step 1b, or an
// earlier delivery of the trigger) read the pending Todos first, so this run's list differs; drive that operation.
async function existingEpochArchiveOperation(db, familyId, memberId, epoch, retry, error) {
  if (error?.message !== "operation_identity_mismatch" || epoch == null) throw error;
  const operationId = archiveCascadeOperationId(familyId, memberId, epoch, retry);
  const existing = (await db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId).get()).data();
  if (existing?.type !== ARCHIVE_CASCADE_TYPE) throw error;
  logger.info("Member archive cascade already created", { familyId, memberId, operationId, state: existing.state });
  return { operationId, adopted: true };
}

async function cascadeMemberArchive(databaseId, familyId, memberId, now = new Date(), restore = false, { epoch = null, retry = 0 } = {}) {
  const db = dbFor(databaseId);
  if (await familyPurgeDue(db, familyId, now)) {
    return { operationId: null, affectedTodoIds: [], state: "skipped", restore };
  }
  const todos = await queryFamilyTodos(db, familyId, memberId);
  const candidates = restore
    ? todos.filter((todo) => todo.status === "archived"
      && todo.member_archive_provenance?.member_id === memberId
      && ["pending", "done", "skipped"].includes(todo.previous_status))
    : todos.filter((todo) => todo.status === "pending");
  const operation = await createLifecycleOperation(
    databaseId,
    familyId,
    restore ? "member-restore-cascade" : ARCHIVE_CASCADE_TYPE,
    candidates.map((todo) => `todo:${todo.id}`),
    {},
    now,
    { subject: restore ? memberId : archiveCascadeSubject(memberId, epoch, retry) },
  ).catch((error) => (restore ? Promise.reject(error) : existingEpochArchiveOperation(db, familyId, memberId, epoch, retry, error)));
  if (retry) {
    await db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operation.operationId)
      .update({ last_error_code: "archive_cascade_retry" });
  }
  const result = await driveMemberArchiveCascade(databaseId, familyId, memberId, operation.operationId, now, restore);
  return {
    operationId: operation.operationId,
    affectedTodoIds: operation.adopted ? [] : candidates.map((todo) => todo.id).sort(),
    state: result.state,
    restore,
  };
}

// S0b and D3: makes sure the archive cascade for the Member's current archived_at has run. A completed
// operation is a no-op, a started one is resumed, a missing one is created, and a failedPermanent one
// gets a successor, at most MAX_ARCHIVE_CASCADE_RETRIES of them. Returns state "stuck" past that cap.
async function ensureMemberArchiveCascade(databaseId, familyId, memberId, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  if (await familyPurgeDue(db, familyId, now)) return { operationId: null, state: "skipped" };
  const member = (await familyRef.collection("members").doc(memberId).get()).data();
  const archivedAt = normalizeDate(member?.archived_at);
  if (!archivedAt) return { operationId: null, state: "skipped" };
  const epoch = archivedAt.getTime();
  for (let retry = 0; retry <= MAX_ARCHIVE_CASCADE_RETRIES; retry += 1) {
    const operationId = archiveCascadeOperationId(familyId, memberId, epoch, retry);
    const operation = await familyRef.collection("lifecycleOperations").doc(operationId).get();
    if (!operation.exists) {
      const created = await cascadeMemberArchive(databaseId, familyId, memberId, now, false, { epoch, retry });
      if (created.state === "failedPermanent") continue;
      return { operationId, state: created.state };
    }
    const state = operation.data()?.state;
    if (state === "failedPermanent") continue;
    if (state === "completed") return { operationId, state };
    const resumed = await driveMemberArchiveCascade(databaseId, familyId, memberId, operationId, now);
    if (resumed.state !== "failedPermanent") return { operationId, state: resumed.state };
  }
  logger.error("archive_cascade_stuck", { databaseId, familyId, memberId });
  return { operationId: null, state: "stuck" };
}

module.exports = {
  cascadeMemberHardDelete,
  cascadeMemberArchive,
  ensureMemberArchiveCascade,
  archiveCascadeOperationId,
  familyPurgeDue,
};
