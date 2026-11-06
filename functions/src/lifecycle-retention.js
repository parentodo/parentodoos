const ARCHIVE_RETENTION_DAYS = 30;
const TERMINAL_OPERATION_RETENTION_DAYS = 7;
const TERMINAL_OPERATION_STATES = new Set(["acknowledged", "rejected"]);
const TERMINAL_OPERATION_CLEANUP_BATCH_LIMIT = 400;
const ACTIVE_TODO_STATUSES = new Set(["pending", "done", "skipped"]);
const ANCHOR_FIELDS = ["birth_date", "is_born", "anchors"];
const FAMILY_HARD_DELETE_SUBCOLLECTIONS = [
  "members",
  "todos",
  "activities",
  "guideSubscriptions",
  "invites",
  "operations",
  "guides",
  "lifecycleOperations",
  "lifecycleMarkers",
];

function toDate(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (typeof value.toDate === "function") return value.toDate();
  if (typeof value === "string" || typeof value === "number") {
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? null : date;
  }
  if (typeof value === "object" && typeof value.seconds === "number") {
    return new Date(value.seconds * 1000 + Math.floor((value.nanoseconds || 0) / 1000000));
  }
  return null;
}

function addDays(date, days) {
  const next = new Date(date.getTime());
  next.setUTCDate(next.getUTCDate() + days);
  return next;
}

function archiveFields(previousStatus, now, completion = {}, archivedBy = "system") {
  if (!ACTIVE_TODO_STATUSES.has(previousStatus)) {
    throw new Error(`Cannot archive non-recoverable todo status: ${previousStatus}`);
  }
  const completionProvenance = previousStatus === "done"
    ? {
      status: "done",
      completed_at: completion.completed_at ?? null,
      completed_by: completion.completed_by ?? null,
    }
    : null;
  return {
    status: "archived",
    archived_at: now,
    archived_by: archivedBy,
    deleted_at: null,
    completed_at: null,
    completed_by: null,
    completion_provenance: completionProvenance,
    pending_purge_at: addDays(now, ARCHIVE_RETENTION_DAYS),
    previous_status: previousStatus,
    updated_at: now,
    updated_by: archivedBy,
  };
}

function isExpiredArchivedTodo(todo, now) {
  const purgeAt = toDate(todo.pending_purge_at);
  return todo.status === "archived" && purgeAt != null && purgeAt.getTime() <= now.getTime();
}

function planExpiredTodoPurge({ todos = [], activities = [] }, now = new Date()) {
  const todoIds = new Set(todos.filter((todo) => isExpiredArchivedTodo(todo, now)).map((todo) => todo.id));
  return {
    todoIds: [...todoIds].sort(),
    activityIds: activities
      .filter((activity) => (activity.target_todo_ids || []).some((id) => todoIds.has(id)))
      .map((activity) => activity.id)
      .sort(),
  };
}
function terminalOperationCleanupCutoff(now = new Date()) {
  return addDays(now, -TERMINAL_OPERATION_RETENTION_DAYS);
}

function planTerminalOperationCleanup({ operations = [] } = {}, now = new Date(), batchLimit = TERMINAL_OPERATION_CLEANUP_BATCH_LIMIT) {
  const cutoff = terminalOperationCleanupCutoff(now);
  const normalizedBatchLimit = Math.max(
    1,
    Math.min(TERMINAL_OPERATION_CLEANUP_BATCH_LIMIT, Math.floor(Number(batchLimit) || TERMINAL_OPERATION_CLEANUP_BATCH_LIMIT)),
  );
  const candidateOperationIds = uniqueStrings(
    operations
      .filter((operation) => {
        const updatedAt = toDate(operation.updated_at);
        return TERMINAL_OPERATION_STATES.has(operation.state)
          && updatedAt != null
          && updatedAt.getTime() < cutoff.getTime();
      })
      .map((operation) => operation.id),
  );

  return {
    cutoff,
    batchLimit: normalizedBatchLimit,
    operationIds: candidateOperationIds.slice(0, normalizedBatchLimit),
    remainingOperationCount: Math.max(0, candidateOperationIds.length - normalizedBatchLimit),
  };
}


function uniqueStrings(values = []) {
  return [...new Set(values.filter((value) => typeof value === "string" && value.length > 0))].sort();
}

function candidateFamilyHardDeleteUserIds(family = {}) {
  return uniqueStrings([
    ...(Array.isArray(family.user_ids) ? family.user_ids : []),
    ...(Array.isArray(family.active_parent_user_ids) ? family.active_parent_user_ids : []),
    ...(Array.isArray(family.archived_parent_user_ids) ? family.archived_parent_user_ids : []),
    family.deletion_requested_by,
  ]);
}

function familyHardDeleteEligibility(family = {}, now = new Date()) {
  if (Array.isArray(family.active_parent_user_ids) && family.active_parent_user_ids.length > 0) {
    return { eligible: false, reason: "active_parents_remaining" };
  }
  const scheduledAt = toDate(family.scheduled_hard_delete_at);
  if (!scheduledAt || scheduledAt.getTime() > now.getTime()) {
    return { eligible: false, reason: "not_due" };
  }
  if (family.deleted_at == null) {
    return { eligible: false, reason: "missing_deleted_at" };
  }
  return {
    eligible: true,
    reason: "eligible",
    userIds: candidateFamilyHardDeleteUserIds(family),
  };
}

function planFamilyHardDelete({ family = {}, users = {}, subcollectionCounts = {} }, now = new Date(), batchLimit = 400) {
  const eligibility = familyHardDeleteEligibility(family, now);
  if (!eligibility.eligible) {
    return { ok: false, reason: eligibility.reason, userIds: [], userIdsToClear: [], subcollectionDeletes: {}, deleteFamily: false };
  }

  const userIdsToClear = eligibility.userIds.filter((uid) => users[uid]?.family_id === family.id);
  let remainingBudget = batchLimit;
  const subcollectionDeletes = {};
  let remainingDocs = 0;
  for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
    const count = Number(subcollectionCounts[name] || 0);
    const deleteCount = Math.min(count, remainingBudget);
    subcollectionDeletes[name] = deleteCount;
    remainingBudget -= deleteCount;
    remainingDocs += count - deleteCount;
  }

  return {
    ok: true,
    reason: remainingDocs > 0 ? "partial" : "complete",
    userIds: eligibility.userIds,
    userIdsToClear,
    subcollectionDeletes,
    deleteFamily: remainingDocs === 0,
    remainingDocs,
  };
}

function planMemberHardDeleteCascade({ todos = [], subscriptions = [] }, memberId, now = new Date()) {
  const todoUpdates = todos
    .filter((todo) => todo.subject_member_id === memberId && todo.status === "pending")
    .map((todo) => ({
      id: todo.id,
      fields: archiveFields(todo.status, now),
      before: todo,
    }))
    .sort((a, b) => a.id.localeCompare(b.id));

  const subscriptionUpdates = subscriptions
    .filter((subscription) => subscription.subject_member_id === memberId)
    .map((subscription) => ({
      id: subscription.id,
      fields: {
        subject_member_id: null,
        member_deleted_at: now,
        deleted_subscription_snapshot: subscription,
        updated_at: now,
      },
    }))
    .sort((a, b) => a.id.localeCompare(b.id));

  const targetTodoIds = todoUpdates.map((update) => update.id);
  const activities = targetTodoIds.length === 0 ? [] : [{
    action: ".memberDeleted",
    created_by: "system",
    target_todo_ids: targetTodoIds,
    before_snapshot: todoUpdates.map((update) => update.before),
    after_snapshot: todoUpdates.map((update) => ({ ...update.before, ...update.fields })),
    previous_status: null,
    created_at: now,
  }];

  return { todoUpdates, subscriptionUpdates, subscriptionIds: subscriptionUpdates.map((row) => row.id), activities };
}

module.exports = {
  ARCHIVE_RETENTION_DAYS,
  TERMINAL_OPERATION_RETENTION_DAYS,
  TERMINAL_OPERATION_STATES,
  TERMINAL_OPERATION_CLEANUP_BATCH_LIMIT,
  ACTIVE_TODO_STATUSES,
  ANCHOR_FIELDS,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  toDate,
  addDays,
  archiveFields,
  isExpiredArchivedTodo,
  planExpiredTodoPurge,
  terminalOperationCleanupCutoff,
  planTerminalOperationCleanup,
  uniqueStrings,
  candidateFamilyHardDeleteUserIds,
  familyHardDeleteEligibility,
  planFamilyHardDelete,
  planMemberHardDeleteCascade,
};
