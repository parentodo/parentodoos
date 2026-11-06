const { deterministicActivityId } = require("./lifecycle-operations");
const { resolveMemberAnchorDate, resolveWindow } = require("./lifecycle");
const { requireOperationId } = require("./chain-shift");
const {
  dbFor,
  assertTransactionAuthority,
  normalizeDate,
  transitionActivity,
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
function canonicalGuideTodo({ item, guideId, subscriptionId, memberId, member, approved, now, actorMemberId }) {
  const scheduleRule = item.schedule_rule || item.scheduleRule;
  if (!item.id || !scheduleRule) throw new Error("guide_item_incomplete");
  const anchorKind = item.anchor_ref?.kind || item.anchor_kind || "birth_date";
  const anchorDate = resolveMemberAnchorDate(member, anchorKind, memberId);
  if (!anchorDate) throw new Error("member_anchor_missing");
  const window = resolveWindow(anchorDate, scheduleRule, 0);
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
    status: "pending", created_at: now, updated_at: now, updated_by: actor,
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
  const activityId = deterministicActivityId(operationId, "unsubscribe");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snap, activitySnap] = await Promise.all([
      transaction.get(ref),
      transaction.get(activityRef),
    ]);
    if (!snap.exists) throw new Error("subscription_not_found");
    const current = snap.data() || {};
    if (activitySnap.exists) {
      const receipt = activitySnap.data() || {};
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at);
      const updatedAt = normalizeDate(receipt.updated_at);
      if (receipt.action !== ".subscriptionUnsubscribed"
        || receipt.operation_id !== operationId
        || receipt.subscription_id !== id
        || !acknowledgedAt
        || !updatedAt) {
        throw new Error("invalid_idempotency_receipt");
      }
      return {
        subscriptionId: id,
        unsubscribed: true,
        revision: Number(receipt.revision),
        idempotent: true,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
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
    transaction.create(activityRef, transitionActivity({
      action: ".subscriptionUnsubscribed",
      familyId,
      actorMemberId,
      actor: authority.actorSnap.data(),
      targetTodoIds: [],
      before: [],
      after: [],
      now,
      operationId,
      extra: {
        subscription_id: id,
        revision,
        updated_at: now,
      },
    }));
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
