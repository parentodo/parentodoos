const {
  deterministicOperationId,
} = require("./lifecycle-operations");
const { archiveFields } = require("./lifecycle");
const { restoredWindowFields } = require("./restore-window");
const {
  dbFor,
  dataWithId,
  assertTransactionAuthority,
  queryFamilySubscriptions,
  queryFamilyTodos,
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
      if (member.deletion_reason === "accountDeleted") throw new Error("member_account_deleted");
      restorable(member);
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
  for (const archivedRevision of [expectedMemberRevision, expectedMemberRevision + 1]) {
    const replayOperationId = deterministicOperationId("member-restore", familyId, restoreSubject(memberId, archivedRevision));
    const replayOperation = await familyRef.collection("lifecycleOperations").doc(replayOperationId).get();
    if (replayOperation.data()?.state === "completed") {
      return {
        ok: true,
        operationId: replayOperationId,
        memberId,
        restoreTodos: true,
        restoredTodoIds: [],
        revision: archivedRevision + 1,
        state: "completed",
        replayed: true,
      };
    }
  }
  const member = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const memberSnap = await transaction.get(memberRef);
    if (!memberSnap.exists) throw new Error("member_not_found");
    return memberSnap.data() || {};
  });
  const archivedRevision = Number(member.revision || 0);
  if (member.deletion_reason === "accountDeleted") throw new Error("member_account_deleted");
  restorable(member);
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
    { subject: restoreSubject(memberId, archivedRevision), revision: archivedRevision },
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
      },
      now,
    );
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async (transaction) => {
        await assertTransactionAuthority(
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

// Only a Member archiveMember can archive (a child) can be restored. A parent's Member is archived by the parent's
// own departure or account deletion; restoring it from another parent's device would make it active again while its
// users doc no longer points at the family (the review lc5-deact F1 state). Client writes cannot clear archived_at
// (validMemberSafeUpdate), so this callable is the only path.
function restorable(member) {
  if (member.role === "parent") throw new Error("member_not_restorable");
  return member;
}

// #123: each archive gives the Member a new revision, so the archived revision names the archive a restore undoes.
// A request may name that revision or the one before it, and both reach the same operation.
function restoreSubject(memberId, archivedRevision) {
  return `${memberId}:archived-revision:${archivedRevision}`;
}

module.exports = {
  cascadeMemberHardDelete,
  cascadeMemberArchive,
  archiveMember,
  restoreMember,
};
