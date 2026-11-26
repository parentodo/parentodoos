const { guideAnchorCivilDate, resolveWindow } = require("./lifecycle");
const { civilNoon } = require("./lifecycle-dates");
const { requireOperationId } = require("./chain-shift");
const { releasedStageFields } = require("./guide-upgrade-finalize");
const {
  dbFor,
  assertTransactionAuthority,
  normalizeDate,
} = require("./adapter-core");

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
// createdByMemberId (OQ2): the Member that creates this Todo, or null for a system add. Required, so no create path
// can forget it.
function canonicalGuideTodo({ item, guideId, subscriptionId, memberId, member, subscription, approved, now, actorMemberId, createdByMemberId }) {
  if (createdByMemberId === undefined) throw new Error("created_by_member_id_required");
  const scheduleRule = item.schedule_rule || item.scheduleRule;
  if (!item.id || !scheduleRule) throw new Error("guide_item_incomplete");
  const anchorKind = item.anchor_ref?.kind || item.anchor_kind || subscription?.anchor_ref?.kind || "birth_date";
  const civilDate = guideAnchorCivilDate({ kind: anchorKind, member, subscription });
  if (!civilDate) throw new Error("member_anchor_missing");
  const window = resolveWindow(civilNoon(civilDate), scheduleRule, 0);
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
    status: "pending", created_at: now, created_by_member_id: createdByMemberId, updated_at: now, updated_by: actor,
    archived_at: null, archived_by: null, previous_status: null,
    deleted_at: null, pending_purge_at: null, completed_at: null, completed_by: null,
  };
}
async function unsubscribeGuide(
  databaseId,
  {
    uid, familyId, operationId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId,
  },
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const id = deterministicSubscriptionId(guideId, subjectMemberId);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("guideSubscriptions").doc(id);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const snap = await transaction.get(ref);
    if (!snap.exists) throw new Error("subscription_not_found");
    const current = snap.data() || {};
    const unsubscribedAt = normalizeDate(current.unsubscribed_at);
    if (current.active === false && unsubscribedAt) {
      // Already in the requested end state: a retry after a lost response, or another parent got there first.
      return {
        subscriptionId: id,
        unsubscribed: true,
        revision: Number(current.revision || 0),
        idempotent: true,
        updatedAt: unsubscribedAt.toISOString(),
        acknowledgedAt: unsubscribedAt.toISOString(),
      };
    }
    if (expectedSubscriptionUpdatedAt != null) {
      const expected = normalizeDate(expectedSubscriptionUpdatedAt);
      const actual = normalizeDate(current.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    }
    const pendingOperationId = current.pending_generation?.operation_id;
    const pendingOperationRef = pendingOperationId
      ? familyRef.collection("lifecycleOperations").doc(pendingOperationId)
      : null;
    const pendingOperationSnap = pendingOperationRef
      ? await transaction.get(pendingOperationRef)
      : null;
    const todoSnap = await transaction.get(familyRef.collection("todos").where("subscription_id", "==", id));
    const currentRevision = Number(current.revision || 0);
    const revision = currentRevision + 1;
    transaction.update(ref, {
      active: false,
      unsubscribed_at: now,
      unsubscribed_by: actorMemberId || "system",
      pending_generation: null,
      pending_upgrade_to: null,
      pending_upgrade_hash: null,
      updated_at: now,
      revision,
    });
    for (const todo of todoSnap.docs) {
      const data = todo.data() || {};
      if (data.pending_generation == null) continue;
      const hiddenStagedAdd = data.status == null;
      if (hiddenStagedAdd) transaction.delete(todo.ref);
      else transaction.update(todo.ref, { ...releasedStageFields(data), updated_at: now });
    }
    if (pendingOperationRef && pendingOperationSnap?.exists
      && !["completed", "superseded", "failedPermanent"].includes(pendingOperationSnap.data()?.state)) {
      transaction.update(pendingOperationRef, {
        state: "superseded",
        terminal_reason: "subscription_unsubscribed",
        lease: null,
        updatedAt: now,
        updated_at: now,
      });
    }
    return {
      subscriptionId: id,
      unsubscribed: true,
      revision,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
    };
  });
}
const {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  retryLifecycleOperation,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  serverTimestamp,
} = require("./lifecycle-operations-store");

module.exports = {
  deterministicSubscriptionId,
  deterministicTodoId,
  approvedGuideVersion,
  canonicalGuideTodo,
  unsubscribeGuide,
};
