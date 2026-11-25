"use strict";

const logger = require("firebase-functions/logger");
const { normalizeCreatedGuideTodo } = require("./guide-window-end");

function todoCreatedHandler(databaseId) {
  return async (event) => {
    if (!event.data) return null;
    const result = await normalizeCreatedGuideTodo(event.data);
    if (["exclusive", "unmatched", "changedSinceCreate"].includes(result.kind)) {
      logger.info("Guide Todo window end on create", { databaseId, ...event.params, kind: result.kind });
    }
    return result;
  };
}

module.exports = { todoCreatedHandler };
