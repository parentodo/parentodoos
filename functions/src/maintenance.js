const {
  planExpiredTodoPurge,
  planTerminalOperationCleanup,
  TERMINAL_OPERATION_STATES,
} = require("./lifecycle");
const { dbFor, dataWithId, normalizeDate } = require("./adapter-core");
const { purgeFamily, recheckPurgedFamilies } = require("./family-purge");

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
      const purge = await purgeFamily(db, familyDoc.ref, now, { markRecheck: true });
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

// createFamilyInvite writes the short code and the invite in one transaction, with expires_at 7 days after created_at.
const INVITE_LIFETIME_MS = 7 * 24 * 60 * 60 * 1000;
// A code stays taken for 30 days after its invite expires (F6), so a person who types an old code gets invite_expired
// and never another family's live invite: createFamilyInvite refuses a code whose document exists.
const INVITE_CODE_QUARANTINE_MS = 30 * 24 * 60 * 60 * 1000;

// The daily purge of expired invites (L69). It walks inviteShortCodes older than the invite lifetime plus the
// quarantine, a single-field query that needs no composite index, and deletes each code with the invite it points at
// once that invite's expires_at is at least the quarantine in the past, used or not, in the same batch. A code whose
// invite is gone is deleted alone. An invite with no expires_at is kept, because acceptJoinFamily still accepts it.
// Kept codes are paged past, so they never starve the codes behind them. Each delete carries the read's updateTime:
// between read and commit, account deletion can free a code and createFamilyInvite can reuse it, or an invite's
// expires_at can move. Such a page fails whole and is left for the next daily run.
async function purgeExpiredInvitesInDb(db, now, { pageSize = 200, maxPages = 25 } = {}) {
  const freeBefore = new Date(now.getTime() - INVITE_CODE_QUARANTINE_MS);
  const cutoff = new Date(freeBefore.getTime() - INVITE_LIFETIME_MS);
  let deletedInviteCount = 0;
  let deletedCodeCount = 0;
  let racedPageCount = 0;
  let cursor = null;
  for (let page = 0; page < maxPages; page += 1) {
    let query = db.collection("inviteShortCodes").where("created_at", "<=", cutoff).orderBy("created_at").limit(pageSize);
    if (cursor) query = query.startAfter(cursor);
    const codes = await query.get();
    if (codes.empty) break;
    const inviteRefs = codes.docs.map((code) => {
      const { family_id: familyId, invite_token: token } = code.data() || {};
      return typeof familyId === "string" && typeof token === "string"
        ? db.collection("family").doc(familyId).collection("invites").doc(token)
        : null;
    });
    const present = inviteRefs.filter(Boolean);
    const inviteSnaps = present.length ? await db.getAll(...present) : [];
    const invitesByPath = new Map(inviteSnaps.map((snap) => [snap.ref.path, snap]));
    const batch = db.batch();
    let pageInvites = 0;
    let pageCodes = 0;
    codes.docs.forEach((code, index) => {
      const invite = inviteRefs[index] && invitesByPath.get(inviteRefs[index].path);
      if (invite?.exists) {
        const expiresAt = normalizeDate(invite.data()?.expires_at);
        if (!expiresAt || expiresAt > freeBefore) return;
        batch.delete(invite.ref, { lastUpdateTime: invite.updateTime });
        pageInvites += 1;
      }
      batch.delete(code.ref, { lastUpdateTime: code.updateTime });
      pageCodes += 1;
    });
    if (pageCodes) {
      try {
        await batch.commit();
        deletedInviteCount += pageInvites;
        deletedCodeCount += pageCodes;
      } catch (error) {
        if (error?.code !== 9) throw error;
        racedPageCount += 1;
      }
    }
    if (codes.size < pageSize) break;
    cursor = codes.docs[codes.docs.length - 1];
  }
  return { deletedInviteCount, deletedCodeCount, racedPageCount, cutoff: cutoff.toISOString() };
}

async function purgeExpiredInvites(databaseId, now = new Date()) {
  return purgeExpiredInvitesInDb(dbFor(databaseId), now);
}

module.exports = {
  purgeExpiredArchivedTodos,
  purgeExpiredTerminalOperations,
  purgeExpiredDeletedFamilies,
  purgeExpiredInvites,
  purgeExpiredInvitesInDb,
};
