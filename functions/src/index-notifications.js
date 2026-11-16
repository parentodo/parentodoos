"use strict";

const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentCreated, onDocumentUpdated, onDocumentDeleted } = require("firebase-functions/v2/firestore");
const { normalizeCreatedGuideTodo } = require("./guide-window-end");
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

const TODO_DOCUMENT = "family/{familyId}/todos/{todoId}";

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
  resumePendingAnchorRecalculations: resumePendingAnchorRecalculationsCallable,
  purgeExpiredAnchorRecalculations: purgeExpiredAnchorRecalculationsCallable,
  onTodoCreatedParentodoDev: onTodoCreatedParentodoDevCallable,
  onTodoCreatedParentodoProd: onTodoCreatedParentodoProdCallable,
  onMemberUpdatedParentodoDev: onMemberUpdatedParentodoDevCallable,
  onMemberUpdatedParentodoProd: onMemberUpdatedParentodoProdCallable,
  onMemberDeletedParentodoDev: onMemberDeletedParentodoDevCallable,
  onMemberDeletedParentodoProd: onMemberDeletedParentodoProdCallable,
  onGuideUpdatedParentodoDev: onGuideUpdatedParentodoDevCallable,
  onGuideUpdatedParentodoProd: onGuideUpdatedParentodoProdCallable,
};
