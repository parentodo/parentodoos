"use strict";

const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentUpdated, onDocumentDeleted } = require("firebase-functions/v2/firestore");
const logger = require("firebase-functions/logger");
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
} = require("./index-shared");

const purgeExpiredArchivedTodosCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) {
    const result = await purgeExpiredArchivedTodos(databaseId);
    results.push({ databaseId, ...result });
  }
  logger.info("Expired archived todo purge complete", { results });
  return results;
});
const purgeExpiredTerminalOperationsCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) {
    const result = await purgeExpiredTerminalOperations(databaseId);
    results.push({ databaseId, ...result });
  }
  logger.info("Expired terminal operation purge complete", { results });
  return results;
});


const purgeExpiredDeletedFamiliesCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) {
    const result = await purgeExpiredDeletedFamilies(databaseId);
    results.push({ databaseId, ...result });
  }
  logger.info("Expired deleted family purge complete", { results });
  return results;
});
const resumePendingAnchorRecalculationsCallable = onSchedule("every 5 minutes", async () => {
  const results = [];
  for (const databaseId of DATABASES) results.push(await resumeAnchorRecalculation(databaseId, null, null));
  return results;
});
const purgeExpiredAnchorRecalculationsCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) results.push(await purgeExpiredAnchorRecalculations(databaseId));
  return results;
});

function memberUpdatedHandler(databaseId) {
  return async (event) => {
    const before = event.data?.before?.data() || {};
    const after = event.data?.after?.data() || {};
    const { familyId, memberId } = event.params;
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

function memberDeletedHandler(databaseId) {
  return async (event) => {
    const { familyId, memberId } = event.params;
    const cascade = await cascadeMemberHardDelete(databaseId, familyId, memberId);
    logger.info("Member hard delete cascade complete", { databaseId, familyId, memberId, cascade });
    return cascade;
  };
}

const onMemberUpdatedParentodoDevCallable = onDocumentUpdated(
  { database: "parentodo-dev", document: MEMBER_DOCUMENT },
  memberUpdatedHandler("parentodo-dev"),
);
const onMemberUpdatedParentodoProdCallable = onDocumentUpdated(
  { database: "parentodo-prod", document: MEMBER_DOCUMENT },
  memberUpdatedHandler("parentodo-prod"),
);
const onMemberDeletedParentodoDevCallable = onDocumentDeleted(
  { database: "parentodo-dev", document: MEMBER_DOCUMENT },
  memberDeletedHandler("parentodo-dev"),
);
const onMemberDeletedParentodoProdCallable = onDocumentDeleted(
  { database: "parentodo-prod", document: MEMBER_DOCUMENT },
  memberDeletedHandler("parentodo-prod"),
);
const emulatorTriggers = {};
if (process.env.FIRESTORE_EMULATOR_HOST) {
  emulatorTriggers.onMemberUpdatedEmulator = onDocumentUpdated(
    { database: "(default)", document: MEMBER_DOCUMENT },
    memberUpdatedHandler("(default)"),
  );
  emulatorTriggers.onMemberDeletedEmulator = onDocumentDeleted(
    { database: "(default)", document: MEMBER_DOCUMENT },
    memberDeletedHandler("(default)"),
  );
}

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

const onGuideUpdatedParentodoDevCallable = onDocumentUpdated(
  { database: "parentodo-dev", document: GUIDE_DOCUMENT },
  guideUpdatedHandler("parentodo-dev"),
);
const onGuideUpdatedParentodoProdCallable = onDocumentUpdated(
  { database: "parentodo-prod", document: GUIDE_DOCUMENT },
  guideUpdatedHandler("parentodo-prod"),
);

module.exports = {
  ...emulatorTriggers,
  purgeExpiredArchivedTodos: purgeExpiredArchivedTodosCallable,
  purgeExpiredTerminalOperations: purgeExpiredTerminalOperationsCallable,
  purgeExpiredDeletedFamilies: purgeExpiredDeletedFamiliesCallable,
  resumePendingAnchorRecalculations: resumePendingAnchorRecalculationsCallable,
  purgeExpiredAnchorRecalculations: purgeExpiredAnchorRecalculationsCallable,
  onMemberUpdatedParentodoDev: onMemberUpdatedParentodoDevCallable,
  onMemberUpdatedParentodoProd: onMemberUpdatedParentodoProdCallable,
  onMemberDeletedParentodoDev: onMemberDeletedParentodoDevCallable,
  onMemberDeletedParentodoProd: onMemberDeletedParentodoProdCallable,
  onGuideUpdatedParentodoDev: onGuideUpdatedParentodoDevCallable,
  onGuideUpdatedParentodoProd: onGuideUpdatedParentodoProdCallable,
};
