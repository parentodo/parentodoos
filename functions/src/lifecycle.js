const { digest } = require("./lifecycle-operations");

const {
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
  candidateFamilyHardDeleteUserIds,
  familyHardDeleteEligibility,
  planFamilyHardDelete,
  planMemberHardDeleteCascade,
} = require("./lifecycle-retention");
const {
  isStrictCivilDate,
  resolveWindow,
  civilNoon,
  todoAnchorOwner,
  guideAnchorCivilDate,
  guideAnchorDatesForTodos,
  subscriptionsWithGuideAnchor,
  memberAnchorRecalculationGate,
  recalculatedSubscriptionAnchor,
  canonicalAnchorSource,
  anchorFingerprint,
  anchorChanged,
  isTerminalMember,
  terminalMemberReason,
} = require("./lifecycle-dates");

function relativeOffsetComponents(todo) {
  const intent = todo.shift_intent || {};
  return intent.kind === "relativeOffset" && intent.offset && typeof intent.offset === "object"
    ? intent.offset
    : {};
}

function planMemberAnchorRecalculation({ todos = [], subscriptions = [] }, memberId, member = {}, now = new Date()) {
  const subscriptionsById = new Map(subscriptions.map((subscription) => [subscription.id, subscription]));
  return todos
    .filter((todo) => todo.status === "pending")
    .filter((todo) => todo.anchor_ref && todoAnchorOwner(todo) === memberId)
    .filter((todo) => todo.schedule_rule && todo.shift_intent?.kind !== "pinned")
    .flatMap((todo) => {
      const civilDate = guideAnchorCivilDate({
        kind: todo.anchor_ref.kind,
        member,
        subscription: subscriptionsById.get(todo.subscription_id),
      });
      if (!civilDate) return [];
      const window = resolveWindow(civilNoon(civilDate), todo.schedule_rule, relativeOffsetComponents(todo));
      const anchorOffset = todo.anchor_offset || todo.shift_intent?.offset || {};
      return [{
        id: todo.id,
        fields: {
          ...window,
          anchor_ref: {
            owner_member_id: todo.anchor_ref.owner_member_id || memberId,
            kind: todo.anchor_ref.kind,
          },
          anchor_offset: Object.keys(anchorOffset).length ? anchorOffset : null,
          updated_at: now,
          updated_by: "system",
        },
      }];
    })
    .sort((a, b) => a.id.localeCompare(b.id));
}

function normalizeGuideItems(guide = {}) {
  const items = Array.isArray(guide.items) ? guide.items : [];
  return new Map(items
    .filter((item) => item && item.id)
    .map((item, index) => [item.id, {
      ...item,
      schedule_rule: item.schedule_rule || item.scheduleRule,
      sort_order: item.sort_order ?? item.sortOrder ?? index,
    }]));
}

function activeTodoForGuideUpgrade(todo) {
  return todo.status === "pending" && todo.shift_intent?.kind !== "pinned";
}

function planCriticalGuideUpgrade({ subscriptions = [], todos = [], members = [], guide = {}, toVersion, now = new Date() }) {
  const itemsById = normalizeGuideItems(guide);
  const membersById = new Map(members.map((member) => [member.id, member]));
  const subscriptionsById = new Map(subscriptions.map((subscription) => [subscription.id, subscription]));
  const guideHash = guide.hash || guide.guide_hash || null;
  const subscriptionUpdates = subscriptions.map((subscription) => {
    const payload = { guide_version: toVersion, guide_hash: guideHash };
    return {
      id: subscription.id,
      fields: {
        pending_generation: {
          operation_id: null,
          version: toVersion,
          hash: digest(payload),
          status: "hidden",
          payload,
        },
        updated_at: now,
      },
    };
  }).sort((a, b) => a.id.localeCompare(b.id));

  const todoUpdates = [];
  for (const todo of todos) {
    if (!subscriptionsById.has(todo.subscription_id) || !activeTodoForGuideUpgrade(todo)) continue;
    const item = itemsById.get(todo.source_guide_item_id);
    if (!item) {
      const removal = {
        operation_id: null,
        version: toVersion,
        hash: digest({
          removed: true,
          subscriptionId: todo.subscription_id,
          sourceGuideItemId: todo.source_guide_item_id,
        }),
        status: "hidden",
        removed: true,
      };
      todoUpdates.push({
        id: todo.id,
        ref: todo.ref,
        before: todo,
        fields: {
          pending_generation: removal,
          updated_at: now,
          updated_by: "system",
        },
      });
      continue;
    }
    if (!item.schedule_rule) throw new Error("incomplete_guide_payload");
    const subscription = subscriptionsById.get(todo.subscription_id);
    const anchorRef = todo.anchor_ref || subscription.anchor_ref;
    const memberId = anchorRef?.owner_member_id || anchorRef?.member_id || todo.subject_member_id;
    const civilDate = guideAnchorCivilDate({
      kind: anchorRef?.kind || "birth_date",
      member: membersById.get(memberId),
      subscription,
    });
    if (!civilDate) throw new Error("incomplete_guide_anchor");
    const window = resolveWindow(civilNoon(civilDate), item.schedule_rule, relativeOffsetComponents(todo));
    const payload = {
      title: item.title || todo.title,
      task_type: item.task_type ?? item.taskType ?? todo.task_type ?? null,
      schedule_rule: item.schedule_rule,
      sort_order: item.sort_order,
      ...window,
      guide_version: toVersion,
      guide_hash: guideHash,
    };
    todoUpdates.push({
      id: todo.id,
      ref: todo.ref,
      before: todo,
      fields: {
        pending_generation: {
          operation_id: null,
          version: toVersion,
          hash: digest(payload),
          status: "hidden",
          payload,
        },
        updated_at: now,
        updated_by: "system",
      },
    });
  }
  todoUpdates.sort((a, b) => a.id.localeCompare(b.id));

  return { subscriptionUpdates, todoUpdates, generation: { version: toVersion, hash: guideHash } };
}

module.exports = {
  relativeOffsetComponents,
  isStrictCivilDate,
  ARCHIVE_RETENTION_DAYS,
  TERMINAL_OPERATION_RETENTION_DAYS,
  TERMINAL_OPERATION_STATES,
  TERMINAL_OPERATION_CLEANUP_BATCH_LIMIT,
  ACTIVE_TODO_STATUSES,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  addDays,
  archiveFields,
  isExpiredArchivedTodo,
  planExpiredTodoPurge,
  terminalOperationCleanupCutoff,
  planTerminalOperationCleanup,
  candidateFamilyHardDeleteUserIds,
  familyHardDeleteEligibility,
  planFamilyHardDelete,
  planMemberHardDeleteCascade,
  anchorChanged,
  ANCHOR_FIELDS,
  canonicalAnchorSource,
  anchorFingerprint,
  isTerminalMember,
  terminalMemberReason,
  resolveWindow,
  guideAnchorCivilDate,
  guideAnchorDatesForTodos,
  subscriptionsWithGuideAnchor,
  memberAnchorRecalculationGate,
  recalculatedSubscriptionAnchor,
  planMemberAnchorRecalculation,
  planCriticalGuideUpgrade,
  relativeOffsetComponents,
  toDate,
};