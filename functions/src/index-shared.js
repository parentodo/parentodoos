"use strict";

const { onCall, HttpsError } = require("firebase-functions/v2/https");
const logger = require("firebase-functions/logger");
const { resolveAuthContext } = require("./firestore-adapter");
const { logCallable } = require("./callable-logging");

const DATABASES = ["parentodo-dev", "parentodo-prod"];
const CALLABLE_DATABASES = process.env.FUNCTIONS_EMULATOR === "true"
  ? [...DATABASES, "(default)"]
  : DATABASES;
const MEMBER_DOCUMENT = "family/{familyId}/members/{memberId}";
const GUIDE_DOCUMENT = "guides/{guideId}";

function callableError(error, callable, context = {}, mappings = {}) {
  if (error instanceof HttpsError) return error;
  const reason = error?.message;
  for (const [code, reasons] of Object.entries(mappings)) {
    // details.reason carries the reason as data: the device ends a queued op only on a membership reason
    // (not_family_member, not_active_parent; D7/LC5), never on another permission-denied.
    if (reasons.includes(reason)) return new HttpsError(code, reason, { reason });
  }
  logger.error("Callable operation failed.", {
    callable,
    ...context,
    errorCode: error?.code || "unknown",
  });
  return new HttpsError("internal", "The operation could not be completed.");
}

function lifecycleError(error, context = {}) {
  if (error instanceof HttpsError) return error;
  if (error?.message === "todo_not_found") return new HttpsError("not-found", "Todo not found.");
  // resolveAuthContext and the actor check refuse an ex-parent; terminal, with the reason as data (D7/LC5).
  if (["not_family_member", "not_active_parent", "actor_member_mismatch"].includes(error?.message)) {
    return new HttpsError("permission-denied", error.message, { reason: error.message });
  }
  // D7 r2 F3: a family that is gone is final too. resolveAuthContext says family_not_found; assertTransactionAuthority
  // says family_deleted when the family is deleted after that read. The device ends the op on either reason.
  if (error?.message === "family_not_found") return new HttpsError("not-found", error.message, { reason: error.message });
  if (error?.message === "family_deleted") {
    return new HttpsError("failed-precondition", error.message, { reason: error.message });
  }
  if (["stale_updated_at", "invalid_archive_transition", "invalid_restore_transition", "todo_not_expired"].includes(error?.message)) {
    return new HttpsError("failed-precondition", "Todo state has changed.");
  }
  if (["invalid_operation_id", "invalid_idempotency_receipt"].includes(error?.message)) {
    return new HttpsError("invalid-argument", error.message);
  }
  logger.error("Lifecycle callable failed.", {
    ...context,
    errorCode: error?.code || "unknown",
  });
  return new HttpsError("internal", "Lifecycle operation failed.");
}

function lifecycleHandler(operation) {
  return onCall(logCallable(operation.name || "lifecycle", async (request) => {
    if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
    const {
      databaseId = "parentodo-dev", operationId, todoId, expectedUpdatedAt,
    } = request.data || {};
    if (!CALLABLE_DATABASES.includes(databaseId) || typeof operationId !== "string"
      || typeof todoId !== "string" || !todoId
      || typeof expectedUpdatedAt !== "string" || !expectedUpdatedAt) {
      throw new HttpsError("invalid-argument", "operationId, todoId, and expectedUpdatedAt are required.");
    }
    try {
      const context = await resolveAuthContext(databaseId, request.auth.uid);
      return await operation(
        databaseId,
        request.auth.uid,
        context.familyId,
        context.actorMemberId,
        todoId,
        expectedUpdatedAt,
        operationId,
      );
    } catch (error) {
      throw lifecycleError(error, {
        callable: operation.name || "lifecycle",
        databaseId,
        uid: request.auth.uid,
        todoId,
      });
    }
  }));
}

module.exports = {
  DATABASES,
  CALLABLE_DATABASES,
  MEMBER_DOCUMENT,
  GUIDE_DOCUMENT,
  callableError,
  lifecycleError,
  lifecycleHandler,
};
