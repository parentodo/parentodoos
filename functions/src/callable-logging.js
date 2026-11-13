"use strict";

// An invite token is the credential that joins a family, and firestore.rules keeps /invites
// server-only, so a credential-shaped key must never reach Cloud Logging.
const REDACTED_KEYS = new Set([
  "token", "inviteToken", "invite_token", "shortCode", "short_code", "password", "secret", "authorization",
]);
const SUMMARIZED_KEYS = new Set(["children"]);

function redactField(key, value) {
  if (REDACTED_KEYS.has(key)) return "[redacted]";
  if (SUMMARIZED_KEYS.has(key) && Array.isArray(value)) return { count: value.length };
  return value;
}

// One structured JSON line for a callable's input and one for its output. telemetry.js merges
// logging.googleapis.com/trace and spanId into these lines, so a log entry leads back to its
// Cloud Trace span.
function logCallableLine(event, name, request, fields) {
  const line = {
    event,
    callable: name,
    uid: request?.auth?.uid ?? null,
    databaseId: request?.data?.databaseId ?? null,
    ...fields,
  };
  let text;
  // Logging must never change a call's outcome: an unserializable payload drops the line, not the result.
  try {
    text = JSON.stringify(line, redactField);
  } catch (error) {
    text = JSON.stringify({ event, callable: name, dropped: "unserializable payload" });
  }
  console.log(text);
}

function logCallable(name, handler) {
  return async (request) => {
    logCallableLine("callable_request", name, request, { input: request?.data ?? null });
    try {
      const output = await handler(request);
      logCallableLine("callable_response", name, request, { output: output ?? null });
      return output;
    } catch (error) {
      logCallableLine("callable_error", name, request, { error: error?.message ?? String(error) });
      throw error;
    }
  };
}

module.exports = { logCallable };
