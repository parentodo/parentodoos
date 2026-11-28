"use strict";

const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { callableError } = require("./index-shared");
const { logCallable } = require("./callable-logging");
const { requestAccountDeletion } = require("./account-deletion");

// The inline run's 45 s deadline bounds the call; the platform timeout is wide (owner order, 2026-11-26).
const deleteAccountCallable = onCall({ timeoutSeconds: 540 }, logCallable("deleteAccount", async (request) => {
  if (!request.auth?.uid) throw new HttpsError("unauthenticated", "Authentication is required.");
  try {
    return await requestAccountDeletion({ uid: request.auth.uid, token: request.auth.token, data: request.data || {} });
  } catch (error) {
    throw callableError(error, "deleteAccount", { uid: request.auth.uid }, {
      "failed-precondition": ["reauth_required"],
    });
  }
}));

module.exports = {
  deleteAccount: deleteAccountCallable,
};
