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
  subscribeGuide,
  resubscribeGuide,
  unsubscribeGuide,
  reconcileLegacyTodoAliases,
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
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

function todoAliasUpdatedHandler(databaseId) {
  return async (event) => {
    const { familyId, todoId } = event.params;
    return reconcileLegacyTodoAliases(databaseId, familyId, todoId,
      event.data?.before?.data() || {}, event.data?.after?.data() || {}, event.authId || null);
  };
}

exports.onTodoAliasUpdatedParentodoDev = onDocumentUpdated(
  { database: "parentodo-dev", document: "family/{familyId}/todos/{todoId}" },
  todoAliasUpdatedHandler("parentodo-dev"),
);
exports.onTodoAliasUpdatedParentodoProd = onDocumentUpdated(
  { database: "parentodo-prod", document: "family/{familyId}/todos/{todoId}" },
  todoAliasUpdatedHandler("parentodo-prod"),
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
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", targetTodoId, chainIntent, expectedUpdatedAtByTodoId } = request.data || {};
  if (!DATABASES.includes(databaseId) || typeof targetTodoId !== "string"
    || !chainIntent || !expectedUpdatedAtByTodoId || Array.isArray(expectedUpdatedAtByTodoId)) {
    throw new HttpsError("invalid-argument", "targetTodoId, chainIntent, and expectedUpdatedAtByTodoId are required.");
  }
  try {
    const result = await commitChainShift(
      databaseId,
      request.auth.uid,
      targetTodoId,
      chainIntent,
      expectedUpdatedAtByTodoId,
    );
    if (!result.ok) throw new HttpsError("failed-precondition", result.reason, result);
    return result;
  } catch (error) {
    if (error instanceof HttpsError) throw error;
    if ([
      "expected_updated_at_by_todo_id_required",
      "invalid_chain_intent",
      "incomplete_chain_scope",
      "target_todo_required",
      "invalid_existing_civil_date",
    ].includes(error.message)) {
      throw new HttpsError("invalid-argument", error.message);
    }
    if (["todo_not_found", "target_not_pending", "target_not_in_scope"].includes(error.message)) {
      throw new HttpsError("failed-precondition", error.message);
    }
    throw new HttpsError("permission-denied", error.message);
  }
});
exports.transitionTodoStatus = onCall(async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", todoId, expectedUpdatedAt, targetStatus } = request.data || {};
  if (!DATABASES.includes(databaseId) || typeof todoId !== "string" || typeof targetStatus !== "string" || !expectedUpdatedAt) {
    throw new HttpsError("invalid-argument", "todoId, expectedUpdatedAt, and targetStatus are required.");
  }
  let context;
  try {
    context = await resolveAuthContext(databaseId, request.auth.uid);
    return await transitionTodoStatus(databaseId, request.auth.uid, context.familyId, context.actorMemberId, todoId, targetStatus, expectedUpdatedAt);
  } catch (error) {
    if (error.message === "stale_updated_at") throw new HttpsError("failed-precondition", error.message);
    if (["todo_not_found", "invalid_status_transition"].includes(error.message)) throw new HttpsError("failed-precondition", error.message);
    throw new HttpsError("permission-denied", error.message);
  }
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
    return await acceptJoinFamily(databaseId, { uid: request.auth.uid, familyId, userId, inviteToken, children });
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
function lifecycleError(error) {
  if (error instanceof HttpsError) return error;
  if (error.message === "todo_not_found") return new HttpsError("not-found", "Todo not found.");
  if (["stale_updated_at", "invalid_archive_transition", "invalid_restore_transition", "todo_not_expired"].includes(error.message)) {
    return new HttpsError("failed-precondition", "Todo state has changed.");
  }
  return new HttpsError("internal", "Lifecycle operation failed.");
}

function lifecycleHandler(operation) {
  return onCall(async (request) => {
    if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
    const { databaseId = "parentodo-dev", todoId, expectedUpdatedAt } = request.data || {};
    if (!DATABASES.includes(databaseId) || typeof todoId !== "string" || !todoId
      || typeof expectedUpdatedAt !== "string" || !expectedUpdatedAt) {
      throw new HttpsError("invalid-argument", "todoId and expectedUpdatedAt are required.");
    }
    try {
      const context = await resolveAuthContext(databaseId, request.auth.uid);
      return await operation(databaseId, request.auth.uid, context.familyId, context.actorMemberId, todoId, expectedUpdatedAt);
    } catch (error) {
      throw lifecycleError(error);
    }
  });
}

exports.archiveTodo = lifecycleHandler(archiveTodo);
exports.restoreTodo = lifecycleHandler(restoreTodo);
exports.hardDeleteExpiredTodo = lifecycleHandler(hardDeleteExpiredTodo);
exports.subscribeGuide = onCall(async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", guideId, subjectMemberId, expectedSubscriptionUpdatedAt } = request.data || {};
  if (!DATABASES.includes(databaseId) || typeof guideId !== "string" || typeof subjectMemberId !== "string") throw new HttpsError("invalid-argument", "guideId and subjectMemberId are required.");
  try {
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    return await subscribeGuide(databaseId, { uid: request.auth.uid, familyId: context.familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId: context.actorMemberId });
  } catch (error) { throw new HttpsError("failed-precondition", error.message); }
});
exports.resubscribeGuide = onCall(async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", guideId, subjectMemberId, expectedSubscriptionUpdatedAt } = request.data || {};
  if (!DATABASES.includes(databaseId) || typeof guideId !== "string" || typeof subjectMemberId !== "string") throw new HttpsError("invalid-argument", "guideId and subjectMemberId are required.");
  try {
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    return await resubscribeGuide(databaseId, { uid: request.auth.uid, familyId: context.familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId: context.actorMemberId });
  } catch (error) { throw new HttpsError("failed-precondition", error.message); }
});
exports.unsubscribeGuide = onCall(async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", guideId, subjectMemberId, expectedSubscriptionUpdatedAt } = request.data || {};
  if (!DATABASES.includes(databaseId) || typeof guideId !== "string" || typeof subjectMemberId !== "string") throw new HttpsError("invalid-argument", "guideId and subjectMemberId are required.");
  try {
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    return await unsubscribeGuide(databaseId, { uid: request.auth.uid, familyId: context.familyId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId: context.actorMemberId });
  } catch (error) { throw new HttpsError("failed-precondition", error.message); }
});
