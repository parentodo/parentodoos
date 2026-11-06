const crypto = require("node:crypto");
const { assertActivityFits } = require("./activity-size");
const {
  deterministicOperationId,
  deterministicActivityId,
  operationManifest,
  MAX_WRITES,
  digest,
  leaseAvailable,
  leaseFor,
  canClaimLease,
  targetRows,
  targetOrdinal,
  deterministicMarkerId,
  retryableOperation,
} = require("./lifecycle-operations");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const anchorHooks = require("./anchor-hooks");
const {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  retryLifecycleOperation,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  serverTimestamp,
} = require("./lifecycle-operations-store");
const {
  planExpiredTodoPurge,
  planTerminalOperationCleanup,
  TERMINAL_OPERATION_STATES,
  planMemberAnchorRecalculation,
  planCriticalGuideUpgrade,
  planChainShiftCommit,
  validateChainIntent,
  resolveMemberAnchorDate,
  resolveWindow,
  archiveFields,
  isExpiredArchivedTodo,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  familyHardDeleteEligibility,
  isStrictCivilDate,
  anchorChanged,
  anchorFingerprint,
  isTerminalMember,
  terminalMemberReason,
} = require("./lifecycle");
const {
  dbFor,
  dataWithId,
  assertTransactionAuthority,
  activityTodoSnapshot,
  anchorActivitySnapshot,
  activitySnapshots,
  activityActorFields,
  transitionActivity,
  normalizeDate,
  callableTodoSnapshot,
  queryFamilyTodos,
  queryFamilySubscriptions,
} = require("./adapter-core");
const {
  purgeExpiredArchivedTodos,
  purgeExpiredTerminalOperations,
  purgeExpiredDeletedFamilies,
  clearFamilyUserLinks,
  deleteFamilySubcollectionChunk,
} = require("./maintenance");
const {
  createInviteToken,
  createInviteShortCode,
  createFamilyInvite,
  inviteProjection,
  consumeInviteLookupQuota,
  lookupFamilyInvite,
  acceptJoinFamily,
} = require("./invites");
const {
  setAnchorRecalculationHooks,
  anchorRecalcPermanentError,
  runAnchorRecalculationPhase,
  anchorRecalcOperationId,
  recalculateMemberAnchors,
  supersedeAnchorRecalculation,
  discoverAnchorRecalculations,
  resumeAnchorRecalculation,
  applyAnchorRecalculationChunk,
  purgeExpiredAnchorRecalculations,
  finalizeAnchorRecalculation,
  recordAnchorRecalcFailure,
} = require("./anchor-recalculation");
const {
  cascadeMemberHardDelete,
  cascadeMemberArchive,
  archiveMember,
  restoreMember,
} = require("./members");
const {
  validateChainShiftActor,
  requireOperationId,
  chainShiftRequestFields,
  assertChainShiftRegistration,
  commitChainShift,
} = require("./chain-shift");
const {
  createCustomTodos,
} = require("./custom-todos");
const {
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  hardDeleteExpiredTodo,
} = require("./todo-lifecycle");
const {
  deterministicSubscriptionId,
  deterministicTodoId,
  approvedGuideVersion,
  canonicalGuideTodo,
  unsubscribeGuide,
} = require("./subscriptions");


const {
  applyCriticalGuideUpgrade,
  upgradeGuide,
} = require("./guide-upgrade");

module.exports = {
  dbFor,
  purgeExpiredArchivedTodos,
  purgeExpiredDeletedFamilies,
  purgeExpiredTerminalOperations,
  createFamilyInvite,
  lookupFamilyInvite,
  consumeInviteLookupQuota,
  acceptJoinFamily,
  recalculateMemberAnchors,
  resumeAnchorRecalculation,
  discoverAnchorRecalculations,
  purgeExpiredAnchorRecalculations,
  setAnchorRecalculationHooks,
  runAnchorRecalculationPhase,
  anchorRecalcPermanentError,
  cascadeMemberHardDelete,
  activityTodoSnapshot,
  activityActorFields,
  transitionActivity,
  cascadeMemberArchive,
  validateChainShiftActor,
  createCustomTodos,
  commitChainShift,
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  archiveMember,
  restoreMember,
  hardDeleteExpiredTodo,
  applyCriticalGuideUpgrade,
  upgradeGuide,
  deterministicSubscriptionId,
  deterministicTodoId,
  unsubscribeGuide,
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  retryLifecycleOperation,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  approvedGuideVersion,
  serverTimestamp,
};
