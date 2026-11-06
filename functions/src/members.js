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

const {
  cascadeMemberHardDelete,
  cascadeMemberArchive,
} = require("./member-cascade");

async function archiveMember(databaseId, uid, familyId, actorMemberId, memberId, reason, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const memberRef = familyRef.collection("members").doc(memberId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const memberSnap = await transaction.get(memberRef);
    if (!memberSnap.exists) throw new Error("member_not_found");
    const member = memberSnap.data() || {};
    if (member.deleted_at != null || member.role === "parent") throw new Error("member_not_archivable");
    if (member.archived_at != null) {
      return {
        ok: true,
        memberId,
        revision: Number(member.revision || 0),
        state: "completed",
        replayed: true,
      };
    }
    const revision = Number(member.revision || 0) + 1;
    transaction.update(memberRef, {
      archived_at: now,
      archived_by: uid,
      deletion_reason: reason,
      revision,
      updated_at: now,
    });
    return {
      ok: true,
      memberId,
      revision,
      state: "completed",
      replayed: false,
    };
  });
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
      if ([expectedMemberRevision + 1, expectedMemberRevision + 2].includes(Number(member.revision || 0))
          && member.archived_at == null) {
        return {
          ok: true,
          operationId: `member-restore:${familyId}:${memberId}:${expectedMemberRevision}:member`,
          memberId,
          restoreTodos: false,
          revision: Number(member.revision || 0),
          state: "completed",
          replayed: true,
        };
      }
      const currentRevision = Number(member.revision || 0);
      if (currentRevision !== expectedMemberRevision && currentRevision !== expectedMemberRevision + 1) {
        throw new Error("stale_member_revision");
      }
      if (member.archived_at == null) throw new Error("member_not_archived");
      const revision = currentRevision + 1;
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
  const archivedRevision = Number(member.revision || 0);
  if (archivedRevision !== expectedMemberRevision && archivedRevision !== expectedMemberRevision + 1) {
    throw new Error("stale_member_revision");
  }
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
    { subject: memberId, revision: archivedRevision },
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
      },
      now,
    );
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async (transaction) => {
        const authority = await assertTransactionAuthority(
          transaction,
          db,
          uid,
          familyId,
          actorMemberId
        );
        const currentSnap = await transaction.get(memberRef);
        if (!currentSnap.exists) throw new Error("member_not_found");
        const current = currentSnap.data() || {};
        if (Number(current.revision || 0) !== archivedRevision) throw new Error("stale_member_revision");
        if (current.archived_at == null || current.deleted_at != null) throw new Error("member_not_archived");
        transaction.update(memberRef, {
          archived_at: null,
          archived_by: null,
          deletion_reason: null,
          revision: archivedRevision + 1,
          updated_at: now,
        });
        transaction.create(familyRef.collection("activities").doc(
          deterministicActivityId(operation.operationId, "member"),
        ), {
          action: ".memberRestored",
          family_id: familyId,
          ...activityActorFields(actorMemberId, authority.actorSnap.data()),
          target_member_ids: [memberId],
          target_todo_ids: [],
          before_snapshot: [{ id: memberId, ...current }],
          after_snapshot: [{
            id: memberId,
            ...current,
            archived_at: null,
            archived_by: null,
            revision: archivedRevision + 1,
          }],
          previous_status: null,
          created_at: now,
          acknowledged_at: now,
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
    revision: archivedRevision + 1,
    state: result.state,
    replayed: result.state === "completed" && member.archived_at == null,
  };
}

module.exports = {
  cascadeMemberHardDelete,
  cascadeMemberArchive,
  archiveMember,
  restoreMember,
};
