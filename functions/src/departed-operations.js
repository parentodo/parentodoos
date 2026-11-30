"use strict";

const logger = require("firebase-functions/logger");
const { dbFor, normalizeDate } = require("./adapter-core");

// LC5: once a parent's Member is archived or deleted, Rules deny that actor every write to its queued op docs
// (isActiveOperationActor, firestore.rules), so only the server can end them.

function becameInactiveParent(before, after) {
  if (after.role !== "parent") return false;
  return (before.archived_at == null && after.archived_at != null)
    || (before.deleted_at == null && after.deleted_at != null);
}

// The one receipt the server writes today is hardDeleteExpiredTodo's, on success only (todo-lifecycle.js).
// A receipt of any other shape proves nothing about the op, so the op is rejected.
function receiptSaysOk(operation, receipt) {
  return receipt != null
    && operation.type === "permanentlyDeleteTodo"
    && receipt.type === "permanentlyDeleteTodo"
    && typeof receipt.todo_id === "string"
    && receipt.todo_id === operation.payload?.todo_id
    && normalizeDate(receipt.acknowledged_at) != null;
}

// F1 (review lc5-deact): skip only when Rules would still let the actor write its op doc
// (isActiveOperationActor): the Member is active AND the actor's users doc still points at this family and Member.
// A Member a peer restored after the parent left (restoreMember has no role check) is not enough.
function actorCanStillWrite(memberSnap, userSnap, familyId, memberId) {
  const member = memberSnap.data() || {};
  const user = userSnap.data() || {};
  return memberSnap.exists && member.archived_at == null && member.deleted_at == null
    && userSnap.exists && user.family_id === familyId && user.member_id === memberId;
}

async function endDepartedParentOperations(databaseId, familyId, memberId, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const memberRef = familyRef.collection("members").doc(memberId);
  const candidates = await familyRef.collection("operations").where("actor_member_id", "==", memberId).get();
  const result = { acknowledged: 0, rejected: 0 };
  for (const candidate of candidates.docs) {
    if (candidate.data().state !== "queued") continue;
    const outcome = await db.runTransaction(async (transaction) => {
      const [memberSnap, operationSnap, receiptSnap] = await Promise.all([
        transaction.get(memberRef),
        transaction.get(candidate.ref),
        transaction.get(familyRef.collection("operationReceipts").doc(candidate.id)),
      ]);
      const operation = operationSnap.data();
      if (!operationSnap.exists || operation.state !== "queued") return null;
      const userSnap = await transaction.get(db.collection("users").doc(operation.actor_uid));
      if (actorCanStillWrite(memberSnap, userSnap, familyId, memberId)) return null;
      const ok = receiptSaysOk(operation, receiptSnap.exists ? receiptSnap.data() : null);
      transaction.update(candidate.ref, {
        state: ok ? "acknowledged" : "rejected",
        last_error_code: ok ? null : "permission_denied",
        updated_at: now,
      });
      return ok ? "acknowledged" : "rejected";
    });
    if (outcome) result[outcome] += 1;
  }
  return result;
}

// Runs apart from the anchor recalculation and the archive cascade of the same trigger: neither can skip it, and its
// failure stops neither.
async function sweepDepartedParentOperations(databaseId, familyId, memberId, before, after) {
  if (!becameInactiveParent(before, after)) return null;
  try {
    const swept = await endDepartedParentOperations(databaseId, familyId, memberId);
    logger.info("Departed parent operation sweep complete", { databaseId, familyId, memberId, swept });
    return swept;
  } catch (error) {
    logger.error("Departed parent operation sweep failed", { databaseId, familyId, memberId, error: String(error?.message || error) });
    return null;
  }
}

module.exports = {
  becameInactiveParent,
  receiptSaysOk,
  endDepartedParentOperations,
  sweepDepartedParentOperations,
};
