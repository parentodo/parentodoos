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
  createCustomTodos,
  resolveCustomTodoWindow,
  unsubscribeGuide,
  resolveAuthContext,
  transitionTodoStatus,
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

const commitChainShiftCallable = onCall(logCallable("commitChainShift", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const {
    databaseId = "parentodo-dev", operationId, targetTodoId, chainIntent, expectedUpdatedAtByTodoId,
    mode = "chain",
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
      ],
      "failed-precondition": [
        "todo_not_found", "target_not_pending", "target_not_in_scope",
        "invalid_idempotency_receipt", "idempotency_request_mismatch", "operation_request_mismatch",
      ],
      "not-found": ["family_not_found"],
    });
  }
}));

const createCustomTodosCallable = onCall(logCallable("createCustomTodos", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const { databaseId = "parentodo-dev", ...payload } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId)) throw new HttpsError("invalid-argument", "Unsupported databaseId.");
  try {
    const result = await createCustomTodos(databaseId, request.auth.uid, payload);
    return result;
  } catch (error) {
    throw callableError(error, "createCustomTodos", {
      databaseId,
      uid: request.auth.uid,
    }, {
      "invalid-argument": [
        "invalid_custom_payload", "invalid_operation_id", "invalid_title", "invalid_subject_members",
        "custom_guide_forbidden", "invalid_pinned_window", "invalid_precision", "invalid_due_at",
        "due_at_requires_day_precision", "invalid_idempotency_receipt", "invalid_selection",
        "invalid_today", "invalid_first_weekday", "invalid_selection_window",
      ],
      "permission-denied": ["not_family_member", "not_active_parent"],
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
        "invalid_first_weekday", "due_at_requires_day_precision",
      ],
      "permission-denied": ["not_family_member", "not_active_parent"],
    });
  }
}));

const transitionTodoStatusCallable = onCall(logCallable("transitionTodoStatus", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  const {
    databaseId = "parentodo-dev", operationId, todoId, expectedUpdatedAt, targetStatus, occurred_on,
  } = request.data || {};
  if (!CALLABLE_DATABASES.includes(databaseId) || typeof operationId !== "string"
    || typeof todoId !== "string" || typeof targetStatus !== "string" || !expectedUpdatedAt) {
    throw new HttpsError("invalid-argument", "operationId, todoId, expectedUpdatedAt, and targetStatus are required.");
  }
  let context;
  try {
    context = await resolveAuthContext(databaseId, request.auth.uid);
    return await transitionTodoStatus(
      databaseId,
      request.auth.uid,
      context.familyId,
      context.actorMemberId,
      todoId,
      targetStatus,
      expectedUpdatedAt,
      operationId,
      occurred_on,
    );
  } catch (error) {
    throw callableError(error, "transitionTodoStatus", {
      databaseId,
      uid: request.auth.uid,
      todoId,
    }, {
      "failed-precondition": ["stale_updated_at", "todo_not_found", "invalid_status_transition"],
      "permission-denied": ["not_family_member", "not_active_parent", "actor_member_mismatch", "family_deleted"],
      "not-found": ["family_not_found"],
      "invalid-argument": [
        "expected_updated_at_required", "invalid_operation_id", "invalid_occurred_on",
        "invalid_idempotency_receipt",
      ],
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
      "invalid-argument": ["invalid_operation_id"],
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
  createCustomTodos: createCustomTodosCallable,
  resolveCustomTodoWindow: resolveCustomTodoWindowCallable,
  transitionTodoStatus: transitionTodoStatusCallable,
  archiveTodo: archiveTodoCallable,
  restoreTodo: restoreTodoCallable,
  hardDeleteExpiredTodo: hardDeleteExpiredTodoCallable,
  upgradeGuide: upgradeGuideCallable,
  unsubscribeGuide: unsubscribeGuideCallable,
};
