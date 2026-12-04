"use strict";

const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentCreated, onDocumentUpdated, onDocumentDeleted } = require("firebase-functions/v2/firestore");
const logger = require("firebase-functions/logger");
const {
  purgeExpiredArchivedTodos,
  purgeExpiredTerminalOperations,
  purgeExpiredAnchorRecalculations,
  purgeExpiredDeletedFamilies,
  purgeExpiredInvites,
  acceptJoinFamily,
  createFamilyInvite,
  lookupFamilyInvite,
  consumeInviteLookupQuota,
  resumeAnchorRecalculation,
  applyCriticalGuideUpgrade,
  upgradeGuide,
  commitChainShift,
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
} = require("./index-shared");
const { guideUpdatedHandler } = require("./guide-upgrade-trigger");
const { memberUpdatedHandler, memberDeletedHandler } = require("./member-triggers");
const { todoCreatedHandler } = require("./todo-triggers");
const { sweepAccountDeletions } = require("./account-deletion");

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


// S3: one database failing does not stop the other. CALLABLE_DATABASES so the emulator's "(default)" is purged too.
const purgeExpiredDeletedFamiliesCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of CALLABLE_DATABASES) {
    try {
      results.push({ databaseId, ...await purgeExpiredDeletedFamilies(databaseId) });
    } catch (error) {
      logger.error("Expired deleted family purge failed", { databaseId, errorCode: error?.code || error?.message || "unknown" });
      results.push({ databaseId, ok: false });
    }
  }
  logger.info("Expired deleted family purge complete", { results });
  return results;
});
const purgeExpiredInvitesCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of CALLABLE_DATABASES) {
    try {
      results.push({ databaseId, ...await purgeExpiredInvites(databaseId) });
    } catch (error) {
      logger.error("Expired invite purge failed", { databaseId, errorCode: error?.code || error?.message || "unknown" });
      results.push({ databaseId, ok: false });
    }
  }
  logger.info("Expired invite purge complete", { results });
  return results;
});
const resumePendingAnchorRecalculationsCallable = onSchedule("every 5 minutes", async () => {
  const results = [];
  for (const databaseId of DATABASES) results.push(await resumeAnchorRecalculation(databaseId, null, null));
  return results;
});
const sweepAccountDeletionsSchedule = onSchedule({ schedule: "every 5 minutes", timeoutSeconds: 540 }, async () => {
  const result = await sweepAccountDeletions();
  logger.info("Account deletion sweep complete", { runCount: result.runs.length, purgedRecordCount: result.purgedRecordCount });
  return result;
});
const purgeExpiredAnchorRecalculationsCallable = onSchedule("every 24 hours", async () => {
  const results = [];
  for (const databaseId of DATABASES) results.push(await purgeExpiredAnchorRecalculations(databaseId));
  return results;
});

const TODO_DOCUMENT = "family/{familyId}/todos/{todoId}";

const onTodoCreatedParentodoDevCallable = onDocumentCreated(
  { database: "parentodo-dev", document: TODO_DOCUMENT },
  todoCreatedHandler("parentodo-dev"),
);
const onTodoCreatedParentodoProdCallable = onDocumentCreated(
  { database: "parentodo-prod", document: TODO_DOCUMENT },
  todoCreatedHandler("parentodo-prod"),
);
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
  emulatorTriggers.onTodoCreatedEmulator = onDocumentCreated(
    { database: "(default)", document: TODO_DOCUMENT },
    todoCreatedHandler("(default)"),
  );
  emulatorTriggers.onMemberDeletedEmulator = onDocumentDeleted(
    { database: "(default)", document: MEMBER_DOCUMENT },
    memberDeletedHandler("(default)"),
  );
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
  purgeExpiredInvites: purgeExpiredInvitesCallable,
  resumePendingAnchorRecalculations: resumePendingAnchorRecalculationsCallable,
  purgeExpiredAnchorRecalculations: purgeExpiredAnchorRecalculationsCallable,
  sweepAccountDeletions: sweepAccountDeletionsSchedule,
  onTodoCreatedParentodoDev: onTodoCreatedParentodoDevCallable,
  onTodoCreatedParentodoProd: onTodoCreatedParentodoProdCallable,
  onMemberUpdatedParentodoDev: onMemberUpdatedParentodoDevCallable,
  onMemberUpdatedParentodoProd: onMemberUpdatedParentodoProdCallable,
  onMemberDeletedParentodoDev: onMemberDeletedParentodoDevCallable,
  onMemberDeletedParentodoProd: onMemberDeletedParentodoProdCallable,
  onGuideUpdatedParentodoDev: onGuideUpdatedParentodoDevCallable,
  onGuideUpdatedParentodoProd: onGuideUpdatedParentodoProdCallable,
};
