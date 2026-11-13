"use strict";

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
    text = JSON.stringify(line);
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
