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
  CALLABLE_DATABASES,
  MEMBER_DOCUMENT,
  GUIDE_DOCUMENT,
  DATABASES,
  callableError,
  lifecycleError,
  lifecycleHandler,
} = require("./index-shared");
const { logCallable } = require("./callable-logging");

const createFamilyInviteCallable = onCall(logCallable("createFamilyInvite", async (request) => {
  if (!request.auth?.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }
  const { databaseId = "parentodo-dev", familyId } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId)) {
    throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  }
  if (typeof familyId !== "string" || !familyId) {
    throw new HttpsError("invalid-argument", "familyId is required.");
  }
  try {
    return await createFamilyInvite(databaseId, { uid: request.auth.uid, familyId });
  } catch (error) {
    throw callableError(error, "createFamilyInvite", {
      databaseId,
      uid: request.auth.uid,
      familyId,
    }, {
      "permission-denied": ["not_family_member", "not_active_parent", "actor_member_mismatch", "family_deleted"],
      "resource-exhausted": ["invite_short_code_exhausted"],
    });
  }
}));

const lookupFamilyInviteCallable = onCall(
  { enforceAppCheck: process.env.FUNCTIONS_EMULATOR !== "true" },
  logCallable("lookupFamilyInvite", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", token, shortCode } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId)) {
    throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  }
  if ((typeof token === "string") === (typeof shortCode === "string") || !(token || shortCode)) {
    throw new HttpsError("invalid-argument", "Exactly one of token or shortCode is required.");
  }
  try {
    await consumeInviteLookupQuota(databaseId, request.auth.uid);
    return await lookupFamilyInvite(databaseId, { token, shortCode });
  } catch (error) {
    throw callableError(error, "lookupFamilyInvite", { databaseId, uid: request.auth.uid }, {
      "not-found": ["invite_not_found"],
      "failed-precondition": ["invite_expired", "account_deletion_requested"],
      "invalid-argument": ["invalid_invite_lookup"],
      "resource-exhausted": ["invite_lookup_rate_limited"],
    });
  }
  })
);

const acceptJoinFamilyCallable = onCall(logCallable("acceptJoinFamily", async (request) => {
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
  if (!CALLABLE_DATABASES.includes(databaseId)) {
    throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  }
  if (request.auth.uid !== userId) {
    throw new HttpsError("permission-denied", "Authenticated user must match userId.");
  }
  if (!familyId || !userId || !inviteToken || !Array.isArray(children)) {
    throw new HttpsError("invalid-argument", "familyId, userId, inviteToken, and children are required.");
  }
  try {
    return await acceptJoinFamily(databaseId, { uid: request.auth.uid, familyId, userId, inviteToken, children });
  } catch (error) {
    throw callableError(error, "acceptJoinFamily", {
      databaseId,
      uid: request.auth.uid,
      familyId,
    }, {
      "not-found": ["family_not_found", "invite_not_found"],
      "failed-precondition": ["family_deleted", "invite_already_used", "invite_expired", "already_in_family", "account_deletion_requested"],
      "permission-denied": ["auth_user_mismatch"],
    });
  }
}));

module.exports = {
  createFamilyInvite: createFamilyInviteCallable,
  lookupFamilyInvite: lookupFamilyInviteCallable,
  acceptJoinFamily: acceptJoinFamilyCallable,
};
