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
  resolveCustomTodoWindow,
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
const { acceptedClientCivilToday } = require("./client-civil-today");

const commitChainShiftCallable = onCall(logCallable("commitChainShift", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const {
    databaseId = "parentodo-dev", operationId, targetTodoId, chainIntent, expectedUpdatedAtByTodoId,
    mode = "chain", time_zone: timeZone,
  } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId) || typeof operationId !== "string"
    || typeof targetTodoId !== "string" || !chainIntent
    || !expectedUpdatedAtByTodoId || Array.isArray(expectedUpdatedAtByTodoId)) {
    throw new HttpsError("invalid-argument", "operationId, targetTodoId, chainIntent, and expectedUpdatedAtByTodoId are required.");
  }
  try {
    const result = await commitChainShift(
      databaseId,
      request.auth.uid,
      targetTodoId,
      chainIntent,
      expectedUpdatedAtByTodoId,
      operationId,
      mode,
      new Date(),
      timeZone,
    );
    if (!result.ok) throw new HttpsError("failed-precondition", result.reason, result);
    return result;
  } catch (error) {
    throw callableError(error, "commitChainShift", {
      databaseId,
      uid: request.auth.uid,
      targetTodoId,
    }, {
      "invalid-argument": [
        "invalid_operation_id",
        "expected_updated_at_by_todo_id_required",
        "invalid_chain_intent",
        "invalid_shift_mode",
        "incomplete_chain_scope",
        "target_todo_required",
        "invalid_existing_civil_date",
        "invalid_client_time_zone",
      ],
      "failed-precondition": [
        "todo_not_found", "target_not_pending", "target_not_in_scope", "window_end_before_today",
        "invalid_idempotency_receipt", "idempotency_request_mismatch", "operation_request_mismatch",
        "guide_anchor_conflict", "operation_terminal",
      ],
      // SY-11 (lead call LC-S5): a membership refusal is terminal, so the device rejects the op instead of retrying.
      "permission-denied": ["not_family_member", "not_active_parent", "actor_member_mismatch"],
      "not-found": ["family_not_found"],
    });
  }
}));

const resolveCustomTodoWindowCallable = onCall(logCallable("resolveCustomTodoWindow", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", ...payload } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId)) throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  try {
    return await resolveCustomTodoWindow(databaseId, request.auth.uid, payload);
  } catch (error) {
    throw callableError(error, "resolveCustomTodoWindow", {
      databaseId,
      uid: request.auth.uid,
    }, {
      "invalid-argument": [
        "invalid_custom_payload", "invalid_operation_id", "invalid_subject_members",
        "invalid_custom_todo_id", "invalid_due_at", "invalid_selection", "invalid_today",
        "invalid_first_weekday", "due_at_requires_day_precision", "invalid_pinned_window",
        "window_end_before_today",
      ],
      "permission-denied": ["not_family_member", "not_active_parent"],
    });
  }
}));

const archiveTodoCallable = lifecycleHandler(archiveTodo);

const restoreTodoCallable = lifecycleHandler(restoreTodo);

const hardDeleteExpiredTodoCallable = lifecycleHandler(hardDeleteExpiredTodo);

const upgradeGuideCallable = onCall(logCallable("upgradeGuide", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const {
    databaseId = "parentodo-dev",
    operationId,
    guideId,
    subjectMemberId,
    toVersion,
    expectedSubscriptionUpdatedAt,
    today,
  } = request.data || {};
  if (
    !CALLABLE_DATABASES.includes(databaseId)
    || typeof operationId !== "string"
    || typeof guideId !== "string"
    || typeof subjectMemberId !== "string"
    || !Number.isInteger(toVersion)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "operationId, guideId, subjectMemberId, and integer toVersion are required.",
    );
  }
  try {
    const clientToday = acceptedClientCivilToday(today, new Date());
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    return await upgradeGuide(databaseId, {
      uid: request.auth.uid,
      familyId: context.familyId,
      actorMemberId: context.actorMemberId,
      guideId,
      subjectMemberId,
      toVersion,
      expectedSubscriptionUpdatedAt,
      operationId,
      today: clientToday,
    });
  } catch (error) {
    throw callableError(error, "upgradeGuide", {
      databaseId,
      uid: request.auth.uid,
      guideId,
      subjectMemberId,
      toVersion,
    }, {
      "permission-denied": ["not_family_member", "not_active_parent", "actor_member_mismatch"],
      "not-found": ["family_not_found", "member_not_found", "guide_not_found", "subscription_not_found"],
      "invalid-argument": ["invalid_operation_id", "invalid_client_today"],
      "failed-precondition": [
        "stale_subscription_updated_at",
        "guide_version_not_approved",
        "subscription_scope_mismatch",
      ],
    });
  }
}));

const unsubscribeGuideCallable = onCall(logCallable("unsubscribeGuide", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const {
    databaseId = "parentodo-dev", operationId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt,
  } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId) || typeof operationId !== "string"
    || typeof guideId !== "string" || typeof subjectMemberId !== "string") {
    throw new HttpsError("invalid-argument", "operationId, guideId, and subjectMemberId are required.");
  }
  try {
    const context = await resolveAuthContext(databaseId, request.auth.uid);
    return await unsubscribeGuide(databaseId, {
      uid: request.auth.uid,
      familyId: context.familyId,
      operationId,
      guideId,
      subjectMemberId,
      expectedSubscriptionUpdatedAt,
      actorMemberId: context.actorMemberId,
    });
  } catch (error) {
    throw callableError(error, "unsubscribeGuide", { databaseId, uid: request.auth.uid, guideId, subjectMemberId }, {
      "permission-denied": ["not_family_member", "not_active_parent", "actor_member_mismatch"],
      "not-found": ["family_not_found", "member_not_found", "guide_not_found", "subscription_not_found"],
      "failed-precondition": ["stale_subscription_updated_at"],
      "invalid-argument": ["invalid_operation_id", "invalid_idempotency_receipt"],
    });
  }
}));

module.exports = {
  commitChainShift: commitChainShiftCallable,
  resolveCustomTodoWindow: resolveCustomTodoWindowCallable,
  archiveTodo: archiveTodoCallable,
  restoreTodo: restoreTodoCallable,
  hardDeleteExpiredTodo: hardDeleteExpiredTodoCallable,
  upgradeGuide: upgradeGuideCallable,
  unsubscribeGuide: unsubscribeGuideCallable,
};
