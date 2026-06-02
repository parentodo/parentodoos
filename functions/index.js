const admin = require("firebase-admin");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentUpdated, onDocumentDeleted } = require("firebase-functions/v2/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const logger = require("firebase-functions/logger");
const {
  purgeExpiredArchivedTodos,
  recalculateMemberAnchors,
  cascadeMemberHardDelete,
  commitChainShift,
} = require("./src/firestore-adapter");

admin.initializeApp();

const DATABASES = ["parentodo-dev", "parentodo-prod"];
const MEMBER_DOCUMENT = "family/{familyId}/members/{memberId}";

exports.purgeExpiredArchivedTodos = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) {
    const result = await purgeExpiredArchivedTodos(databaseId);
    results.push({ databaseId, ...result });
  }
  logger.info("Expired archived todo purge complete", { results });
  return results;
});

function memberUpdatedHandler(databaseId) {
  return async (event) => {
    const before = event.data?.before?.data() || {};
    const after = event.data?.after?.data() || {};
    const { familyId, memberId } = event.params;
    const recalc = await recalculateMemberAnchors(databaseId, familyId, memberId, before, after);
    if ((before.deleted_at == null && after.deleted_at != null) || before.deletion_reason !== after.deletion_reason) {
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
  const result = await commitChainShift(databaseId, familyId, actorMemberId, updates);
  if (!result.ok) {
    throw new HttpsError("failed-precondition", result.reason, result);
  }
  return result;
});
