const {
  deterministicActivityId,
  deterministicOperationId,
  digest,
  MAX_WRITES,
} = require("./lifecycle-operations");
const { planCriticalGuideUpgrade } = require("./lifecycle");
const { requireOperationId } = require("./chain-shift");
const anchorHooks = require("./anchor-hooks");
const {
  deterministicSubscriptionId,
  deterministicTodoId,
  approvedGuideVersion,
  canonicalGuideTodo,
} = require("./subscriptions");
const {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  finalizeLifecycleOperation,
} = require("./lifecycle-operations-store");
const {
  dbFor,
  dataWithId,
  assertTransactionAuthority,
  normalizeDate,
  transitionActivity,
} = require("./adapter-core");

const { applyCriticalGuideUpgrade } = require("./guide-upgrade-apply");

async function upgradeGuide(
  databaseId,
  {
    uid, familyId, actorMemberId, operationId, guideId, subjectMemberId, toVersion,
    expectedSubscriptionUpdatedAt,
  },
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const guideRef = db.collection("guides").doc(guideId);
  const subscriptionRef = db.collection("family").doc(familyId).collection("guideSubscriptions").doc(
    deterministicSubscriptionId(guideId, subjectMemberId),
  );
  const checked = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [guideSnap, memberSnap, subscriptionSnap] = await Promise.all([
      transaction.get(guideRef),
      transaction.get(db.collection("family").doc(familyId).collection("members").doc(subjectMemberId)),
      transaction.get(subscriptionRef),
    ]);
    if (!guideSnap.exists) throw new Error("guide_not_found");
    if (!memberSnap.exists || memberSnap.data()?.role !== "child" || memberSnap.data()?.deleted_at != null) {
      throw new Error("member_not_found");
    }
    if (!subscriptionSnap.exists) throw new Error("subscription_not_found");
    const subscription = subscriptionSnap.data() || {};
    const approved = approvedGuideVersion(guideSnap.data() || {});
    if (Number(toVersion) !== approved.version || !approved.hash) throw new Error("guide_version_not_approved");
    const expected = normalizeDate(expectedSubscriptionUpdatedAt);
    const actual = normalizeDate(subscription.updated_at);
    const payloadHash = digest({
      guideId,
      toVersion: Number(toVersion),
      publicationHash: approved.hash,
      clientOperationId: operationId,
    });
    const resumableOperationId = deterministicOperationId(
      `guide-upgrade-${guideId}-${Number(toVersion)}`,
      familyId,
      guideId,
      Number(toVersion),
      approved.hash,
      payloadHash
    );
    const operationSnap = await transaction.get(
      db.collection("family").doc(familyId).collection("lifecycleOperations").doc(resumableOperationId)
    );
    if (subscription.guide_id !== guideId || subscription.subject_member_id !== subjectMemberId) {
      throw new Error("subscription_scope_mismatch");
    }
    if (operationSnap.exists && operationSnap.data()?.state === "completed") {
      const receipt = operationSnap.data();
      const acknowledgedAt = normalizeDate(receipt.finalizedAt || receipt.updatedAt || receipt.updated_at);
      if (receipt.type !== `guide-upgrade-${guideId}-${Number(toVersion)}` || !acknowledgedAt) {
        throw new Error("invalid_idempotency_receipt");
      }
      return {
        guide: guideSnap.data() || {},
        subscription,
        replay: {
          operationId: resumableOperationId,
          subscriptionId: subscriptionRef.id,
          updatedAt: acknowledgedAt.toISOString(),
          acknowledgedAt: acknowledgedAt.toISOString(),
        },
      };
    }
    const isResuming = subscription.pending_generation?.operation_id === resumableOperationId
      && subscription.active !== false
      && subscription.unsubscribed_at == null;
    if ((!expected || !actual || expected.getTime() !== actual.getTime()) && !isResuming) {
      throw new Error("stale_subscription_updated_at");
    }
    return { guide: guideSnap.data() || {}, subscription };
  });
  if (checked.replay) return { ok: true, idempotent: true, ...checked.replay };
  const current = checked.subscription;
  const active = current.active_generation;
  if (Number(current.guide_version) === Number(toVersion)
    && current.guide_hash === (checked.guide.active_hash || checked.guide.hash || checked.guide.guide_hash)
    && active?.operation_id) {
    return {
      ok: true,
      operationId: active.operation_id,
      idempotent: true,
      subscriptionId: subscriptionRef.id,
      updatedAt: normalizeDate(current.updated_at)?.toISOString(),
      acknowledgedAt: normalizeDate(current.updated_at)?.toISOString(),
    };
  }
  return applyCriticalGuideUpgrade(
    databaseId,
    guideId,
    checked.guide,
    Number(toVersion),
    now,
    { familyId, subjectMemberId, operationId },
  );
}

module.exports = {
  applyCriticalGuideUpgrade,
  upgradeGuide,
};
