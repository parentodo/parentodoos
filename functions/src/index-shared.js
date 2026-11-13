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
    if (reasons.includes(reason)) return new HttpsError(code, reason);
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
