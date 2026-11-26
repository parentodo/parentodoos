"use strict";

const logger = require("firebase-functions/logger");
const {
  recalculateMemberAnchors,
  cascadeMemberHardDelete,
  cascadeMemberArchive,
} = require("./firestore-adapter");
const { sweepDepartedParentOperations } = require("./departed-operations");

function memberUpdatedHandler(databaseId) {
  return async (event) => {
    const before = event.data?.before?.data() || {};
    const after = event.data?.after?.data() || {};
    const { familyId, memberId } = event.params;
    await sweepDepartedParentOperations(databaseId, familyId, memberId, before, after);
    const recalc = await recalculateMemberAnchors(databaseId, familyId, memberId, before, after, event.id);
    if (before.deleted_at == null && after.deleted_at != null) {
      const cascade = await cascadeMemberHardDelete(databaseId, familyId, memberId);
      logger.info("Member deletion cascade complete", { databaseId, familyId, memberId, recalc, cascade });
      return { recalc, cascade };
    }
    if (before.archived_at == null && after.archived_at != null) {
      const cascade = await cascadeMemberArchive(databaseId, familyId, memberId);
      logger.info("Member archive cascade complete", { databaseId, familyId, memberId, recalc, cascade });
      return { recalc, cascade };
    }
    logger.info("Member anchor recalculation complete", { databaseId, familyId, memberId, recalc });
    return { recalc };
  };
}

module.exports = { memberUpdatedHandler };
