const admin = require("firebase-admin");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentUpdated, onDocumentDeleted } = require("firebase-functions/v2/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const logger = require("firebase-functions/logger");
const {
  purgeExpiredArchivedTodos,
  purgeExpiredDeletedFamilies,
  acceptJoinFamily,
  recalculateMemberAnchors,
  cascadeMemberHardDelete,
  applyCriticalGuideUpgrade,
  commitChainShift,
  validateChainShiftActor,
} = require("./src/firestore-adapter");

admin.initializeApp();

const DATABASES = ["parentodo-dev", "parentodo-prod"];
const MEMBER_DOCUMENT = "family/{familyId}/members/{memberId}";
const GUIDE_DOCUMENT = "guides/{guideId}";

exports.purgeExpiredArchivedTodos = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) {
    const result = await purgeExpiredArchivedTodos(databaseId);
    results.push({ databaseId, ...result });
  }
  logger.info("Expired archived todo purge complete", { results });
  return results;
});

exports.purgeExpiredDeletedFamilies = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) {
    const result = await purgeExpiredDeletedFamilies(databaseId);
    results.push({ databaseId, ...result });
  }
  logger.info("Expired deleted family purge complete", { results });
  return results;
});

function memberUpdatedHandler(databaseId) {
  return async (event) => {
    const before = event.data?.before?.data() || {};
    const after = event.data?.after?.data() || {};
    const { familyId, memberId } = event.params;
    const recalc = await recalculateMemberAnchors(databaseId, familyId, memberId, before, after);
    if (before.deleted_at == null && after.deleted_at != null) {
      const cascade = await cascadeMemberHardDelete(databaseId, familyId, memberId);
      logger.info("Member deletion cascade complete", { databaseId, familyId, memberId, recalc, cascade });
      return { recalc, cascade };
    }
    logger.info("Member anchor recalculation complete", { databaseId, familyId, memberId, recalc });
    return { recalc };
  };
}

function memberDeletedHandler(databaseId) {
  return async (event) => {
    const { familyId, memberId } = event.params;
    const cascade = await cascadeMemberHardDelete(databaseId, familyId, memberId);
    logger.info("Member hard delete cascade complete", { databaseId, familyId, memberId, cascade });
    return cascade;
  };
}

exports.onMemberUpdatedParentodoDev = onDocumentUpdated(
  { database: "parentodo-dev", document: MEMBER_DOCUMENT },
  memberUpdatedHandler("parentodo-dev"),
);
exports.onMemberUpdatedParentodoProd = onDocumentUpdated(
  { database: "parentodo-prod", document: MEMBER_DOCUMENT },
  memberUpdatedHandler("parentodo-prod"),
);
exports.onMemberDeletedParentodoDev = onDocumentDeleted(
  { database: "parentodo-dev", document: MEMBER_DOCUMENT },
  memberDeletedHandler("parentodo-dev"),
);
exports.onMemberDeletedParentodoProd = onDocumentDeleted(
  { database: "parentodo-prod", document: MEMBER_DOCUMENT },
  memberDeletedHandler("parentodo-prod"),
);

function guideUpdatedHandler(databaseId) {
  return async (event) => {
    const before = event.data?.before?.data() || {};
    const after = event.data?.after?.data() || {};
    const { guideId } = event.params;
    const beforeVersion = Number(before.version || before.guide_version || 0);
    const afterVersion = Number(after.version || after.guide_version || 0);
    if (after.update_policy !== "critical" || afterVersion <= beforeVersion) {
      logger.info("Guide update did not require critical migration", { databaseId, guideId, beforeVersion, afterVersion });
      return { ok: true, skipped: true };
    }
    const result = await applyCriticalGuideUpgrade(databaseId, guideId, after, afterVersion);
    logger.info("Critical guide upgrade applied", { databaseId, guideId, afterVersion, result });
    return result;
  };
}

exports.onGuideUpdatedParentodoDev = onDocumentUpdated(
  { database: "parentodo-dev", document: GUIDE_DOCUMENT },
  guideUpdatedHandler("parentodo-dev"),
);
exports.onGuideUpdatedParentodoProd = onDocumentUpdated(
  { database: "parentodo-prod", document: GUIDE_DOCUMENT },
  guideUpdatedHandler("parentodo-prod"),
);

exports.commitChainShift = onCall(async (request) => {
  if (!request.auth?.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }
  const { databaseId = "parentodo-dev", familyId, actorMemberId, updates } = request.data || {};
  if (!DATABASES.includes(databaseId)) {
    throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  }
  if (!familyId || !actorMemberId || !Array.isArray(updates) || updates.length === 0) {
    throw new HttpsError("invalid-argument", "familyId, actorMemberId, and updates are required.");
  }
  const actor = await validateChainShiftActor(databaseId, familyId, actorMemberId, request.auth.uid);
  if (!actor.ok) {
    throw new HttpsError("permission-denied", actor.reason, actor);
  }
  const result = await commitChainShift(databaseId, familyId, actorMemberId, updates);
  if (!result.ok) {
    throw new HttpsError("failed-precondition", result.reason, result);
  }
  return result;
});

exports.acceptJoinFamily = onCall(async (request) => {
  if (!request.auth?.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }
  const {
    databaseId = "parentodo-dev",
    familyId,
    userId,
    inviteToken,
    children = [],
  } = request.data || {};
  if (!DATABASES.includes(databaseId)) {
    throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  }
  if (request.auth.uid !== userId) {
    throw new HttpsError("permission-denied", "Authenticated user must match userId.");
  }
  if (!familyId || !userId || !inviteToken || !Array.isArray(children)) {
    throw new HttpsError("invalid-argument", "familyId, userId, inviteToken, and children are required.");
  }
  try {
    return await acceptJoinFamily(databaseId, { familyId, userId, inviteToken, children });
  } catch (error) {
    const reason = error?.message || "join_failed";
    if (["family_not_found", "invite_not_found"].includes(reason)) {
      throw new HttpsError("not-found", reason);
    }
    if (["family_deleted", "invite_already_used", "invite_expired", "already_in_family"].includes(reason)) {
      throw new HttpsError("failed-precondition", reason);
    }
    throw error;
  }
});
