"use strict";

const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentUpdated, onDocumentDeleted } = require("firebase-functions/v2/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const {
  purgeExpiredArchivedTodos,
  purgeExpiredTerminalOperations,
  purgeExpiredAnchorRecalculations,
  purgeExpiredDeletedFamilies,
  acceptJoinFamily,
  createFamilyInvite,
  lookupFamilyInvite,
  consumeInviteLookupQuota,
  recalculateMemberAnchors,
  resumeAnchorRecalculation,
  cascadeMemberHardDelete,
  cascadeMemberArchive,
  applyCriticalGuideUpgrade,
  upgradeGuide,
  commitChainShift,
  unsubscribeGuide,
  resolveAuthContext,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
  archiveMember,
  restoreMember,
} = require("./firestore-adapter");
const {
  DATABASES,
  CALLABLE_DATABASES,
  MEMBER_DOCUMENT,
  GUIDE_DOCUMENT,
  callableError,
  lifecycleError,
  lifecycleHandler,
} = require("./index-shared");
const { logCallable } = require("./callable-logging");

const archiveMemberCallable = onCall(logCallable("archiveMember", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", familyId, memberId, reason } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId) || typeof familyId !== "string" || !familyId
    || typeof memberId !== "string" || !memberId || typeof reason !== "string" || !reason) {
    throw new HttpsError("invalid-argument", "familyId, memberId, and reason are required.");
  }
  try {
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    if (context.familyId !== familyId) throw new Error("family_scope_mismatch");
    return await archiveMember(
      databaseId,
      request.auth.uid,
      familyId,
      context.actorMemberId,
      memberId,
      reason,
    );
  } catch (error) {
    throw callableError(error, "archiveMember", {
      databaseId,
      uid: request.auth.uid,
      familyId,
      memberId,
    }, {
      "not-found": ["member_not_found"],
      "failed-precondition": ["member_not_archivable"],
      "permission-denied": [
        "not_family_member", "not_active_parent", "actor_member_mismatch", "family_deleted", "family_scope_mismatch",
      ],
    });
  }
}));

const restoreMemberCallable = onCall(logCallable("restoreMember", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const {
    databaseId = "parentodo-dev",
    memberId,
    restoreTodos = false,
    expectedMemberRevision = 0,
  } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId) || typeof memberId !== "string"
    || typeof restoreTodos !== "boolean" || !Number.isInteger(expectedMemberRevision) || expectedMemberRevision < 0) {
    throw new HttpsError("invalid-argument", "memberId, restoreTodos, and expectedMemberRevision are required.");
  }
  try {
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    return await restoreMember(
      databaseId,
      request.auth.uid,
      context.familyId,
      context.actorMemberId,
      memberId,
      restoreTodos,
      expectedMemberRevision,
    );
  } catch (error) {
    throw callableError(error, "restoreMember", {
      databaseId,
      uid: request.auth.uid,
      memberId,
    }, {
      "failed-precondition": [
        "stale_member_revision", "member_not_archived", "member_not_restorable", "operation_identity_mismatch",
        "member_account_deleted",
      ],
      "not-found": ["member_not_found"],
      "permission-denied": ["not_family_member", "not_active_parent", "actor_member_mismatch", "family_deleted"],
    });
  }
}));

module.exports = {
  archiveMember: archiveMemberCallable,
  restoreMember: restoreMemberCallable,
};
