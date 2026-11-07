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
  addCalendarComponents,
  componentsValue,
  isoDateString,
  resolveWindow,
  resolveMemberAnchorDate,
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

const SHIFT_MODES = ["soloRelative", "soloPinned", "chain"];

function validateShiftMode(mode) {
  if (!SHIFT_MODES.includes(mode)) throw new Error("invalid_shift_mode");
  return mode;
}

function addShiftOffsets(a = {}, b = {}) {
  return {
    year: componentsValue(a, "year") + componentsValue(b, "year"),
    month: componentsValue(a, "month") + componentsValue(b, "month"),
    week_of_year: componentsValue(a, "weekOfYear", "week_of_year")
      + componentsValue(b, "weekOfYear", "week_of_year"),
    week_of_month: componentsValue(a, "weekOfMonth", "week_of_month")
      + componentsValue(b, "weekOfMonth", "week_of_month"),
    day: componentsValue(a, "day") + componentsValue(b, "day"),
  };
}

function shiftedIntentForExisting(existingIntent, delta) {
  const intent = existingIntent || {};
  if (intent.kind === "pinned") {
    if (!isStrictCivilDate(intent.start) || !isStrictCivilDate(intent.end)) {
      throw new Error("invalid_existing_civil_date");
    }
    return {
      kind: "pinned",
      start: isoDateString(addCalendarComponents(new Date(`${intent.start}T12:00:00.000Z`), delta)),
      end: isoDateString(addCalendarComponents(new Date(`${intent.end}T12:00:00.000Z`), delta)),
      precision: intent.precision || "day",
    };
  }
  if (intent.kind === "relativeOffset") {
    return { kind: "relativeOffset", offset: addShiftOffsets(intent.offset, delta) };
  }
  return { kind: "relativeOffset", offset: addShiftOffsets({}, delta) };
}

function sortChainCandidates(candidates = []) {
  const sortOrderOf = (todo) => (Number.isInteger(todo.sort_order)
    ? todo.sort_order
    : Number.MAX_SAFE_INTEGER);
  return [...candidates].sort((a, b) =>
    String(a.window_start || "").localeCompare(String(b.window_start || ""))
    || sortOrderOf(a) - sortOrderOf(b)
    || String(a.id).localeCompare(String(b.id)));
}

function scopedRevisions(beforeTodos, revisions) {
  const entries = beforeTodos.map((todo) => [todo.id, revisions[todo.id]]);
  return Object.fromEntries(entries.filter(([, value]) => value !== undefined));
}

function selectShiftScope({ candidates = [], targetTodoId, requestedIds = [], mode = "chain" }) {
  validateShiftMode(mode);
  const targetIndex = candidates.findIndex((todo) => todo.id === targetTodoId);
  if (targetIndex < 0) return { ok: false, reason: "target_not_in_scope" };
  const requested = [...new Set(requestedIds)].sort();
  const predecessorTodo = targetIndex > 0 ? candidates[targetIndex - 1] : null;
  if (mode !== "chain") {
    if (requested.length !== 1 || requested[0] !== targetTodoId) {
      return { ok: false, reason: "incomplete_chain_scope" };
    }
    return { ok: true, beforeTodos: [candidates[targetIndex]], predecessorTodo };
  }
  const suffix = candidates.slice(targetIndex);
  const suffixIds = suffix.map((todo) => todo.id).sort();
  const allIds = candidates.map((todo) => todo.id).sort();
  const legacyFullScope = requested.length === allIds.length
    && allIds.every((id) => requested.includes(id));
  if (!legacyFullScope
    && (suffixIds.length !== requested.length
      || suffixIds.some((id, index) => id !== requested[index]))) {
    return { ok: false, reason: "incomplete_chain_scope" };
  }
  return { ok: true, beforeTodos: suffix, predecessorTodo };
}

function planMemberAnchorRecalculation({ todos = [] }, memberId, beforeMember = {}, afterMember = {}, now = new Date()) {
  if (!anchorChanged(beforeMember, afterMember)) return [];
  return todos
    .filter((todo) => todo.status === "pending")
    .filter((todo) => todo.anchor_ref && (todo.anchor_ref.owner_member_id || todo.anchor_ref.member_id) === memberId)
    .filter((todo) => todo.schedule_rule && todo.shift_intent?.kind !== "pinned")
    .flatMap((todo) => {
      const kind = todo.anchor_ref.kind;
      const anchorDate = resolveMemberAnchorDate(afterMember, kind, memberId);
      if (!anchorDate) return [];
      const window = resolveWindow(anchorDate, todo.schedule_rule, relativeOffsetComponents(todo));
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


function dateFromWindowStart(todo) {
  if (!todo.window_start) return null;
  const date = new Date(`${todo.window_start}T12:00:00.000Z`);
  return Number.isNaN(date.getTime()) ? null : date;
}
function isStrictCivilDate(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T12:00:00.000Z`);
  return !Number.isNaN(date.getTime()) && isoDateString(date) === value;
}

function validateChainIntent(intent) {
  if (!intent || typeof intent !== "object" || Array.isArray(intent)
    || !["relativeOffset", "pinned"].includes(intent.kind)) throw new Error("invalid_chain_intent");
  if (intent.kind === "relativeOffset") {
    if (!intent.offset || typeof intent.offset !== "object"
      || Object.keys(intent.offset).some((key) => !["year", "month", "weekOfYear", "week_of_year", "weekOfMonth", "week_of_month", "day"].includes(key))
      || Object.values(intent.offset).some((value) => !Number.isInteger(value))) {
      throw new Error("invalid_chain_intent");
    }
  }
  if (intent.kind === "pinned"
    && (!isStrictCivilDate(intent.window_start) || !isStrictCivilDate(intent.window_end))) {
    throw new Error("invalid_chain_intent");
  }
  return intent;
}

function planChainShiftCommit({
  beforeTodos = [],
  predecessorTodo = null,
  targetTodoId,
  chainIntent,
  expectedUpdatedAtByTodoId,
  updates: rawUpdates,
  actorMemberId = "system",
  mode = "chain",
  now = new Date(),
}) {
  if (rawUpdates !== undefined) throw new Error("raw_shift_fields_rejected");
  if (!Array.isArray(beforeTodos) || !beforeTodos.length) throw new Error("incomplete_chain_scope");
  if (typeof targetTodoId !== "string" || !targetTodoId) throw new Error("target_todo_required");
  validateShiftMode(mode);
  validateChainIntent(chainIntent);
  if (!expectedUpdatedAtByTodoId || typeof expectedUpdatedAtByTodoId !== "object"
    || Array.isArray(expectedUpdatedAtByTodoId)) throw new Error("expected_updated_at_by_todo_id_required");

  const targetIndex = beforeTodos.findIndex((todo) => todo.id === targetTodoId);
  if (targetIndex < 0) throw new Error("target_not_in_scope");
  const authoritative = mode === "chain"
    ? beforeTodos.slice(targetIndex)
    : [beforeTodos[targetIndex]];
  const expectedIds = authoritative.map((todo) => todo.id).sort();
  const suppliedIds = Object.keys(expectedUpdatedAtByTodoId).sort();
  const legacyFullScope = targetIndex > 0
    && suppliedIds.length === beforeTodos.length
    && beforeTodos.every((todo) => suppliedIds.includes(todo.id));
  if (legacyFullScope && !predecessorTodo) predecessorTodo = beforeTodos[targetIndex - 1];
  if (!legacyFullScope
    && (expectedIds.length !== suppliedIds.length || expectedIds.some((id, index) => id !== suppliedIds[index]))) {
    throw new Error("incomplete_chain_scope");
  }

  const beforeById = new Map(authoritative.map((todo) => [todo.id, todo]));
  const stale = authoritative.filter((todo) => {
    const expected = toDate(expectedUpdatedAtByTodoId[todo.id]);
    const actual = toDate(todo.updated_at);
    return !expected || !actual || expected.getTime() !== actual.getTime();
  }).map((todo) => todo.id);
  if (stale.length) return chainShiftConflictResult(stale);

  const updates = authoritative.map((todo) => {
    const currentStart = dateFromWindowStart(todo);
    const currentEnd = todo.window_end ? new Date(`${todo.window_end}T12:00:00.000Z`) : currentStart;
    if (!currentStart || !currentEnd || !isStrictCivilDate(todo.window_start) || !isStrictCivilDate(todo.window_end)) {
      throw new Error("invalid_existing_civil_date");
    }
    let start = currentStart;
    let end = currentEnd;
    if (chainIntent.kind === "pinned" && todo.id === targetTodoId) {
      start = new Date(`${chainIntent.window_start}T12:00:00.000Z`);
      end = new Date(`${chainIntent.window_end}T12:00:00.000Z`);
    } else if (chainIntent.kind === "relativeOffset") {
      start = addCalendarComponents(currentStart, chainIntent.offset);
      end = addCalendarComponents(currentEnd, chainIntent.offset);
    }
    let resultingIntent = chainIntent;
    if (chainIntent.kind === "pinned") {
      resultingIntent = {
        kind: "pinned",
        start: isoDateString(start),
        end: isoDateString(end),
        precision: todo.precision || "day",
      };
    } else if (authoritative.length === 1
      && !todo.guide_id
      && !todo.subscription_id) {
      resultingIntent = {
        kind: "pinned",
        start: isoDateString(start),
        end: isoDateString(end),
        precision: todo.precision || "day",
      };
    } else if (mode === "soloPinned") {
      resultingIntent = {
        kind: "pinned",
        start: isoDateString(start),
        end: isoDateString(end),
        precision: todo.precision || "day",
      };
    } else if (mode === "soloRelative") {
      resultingIntent = { kind: "relativeOffset", offset: addShiftOffsets({}, chainIntent.offset) };
    } else if (chainIntent.kind === "relativeOffset") {
      resultingIntent = shiftedIntentForExisting(todo.shift_intent, chainIntent.offset);
    }
    return {
      id: todo.id,
      fields: {
        window_start: isoDateString(start),
        window_end: isoDateString(end),
        precision: todo.precision || "day",
        shift_intent: resultingIntent,
        anchor_offset: resultingIntent.offset || todo.anchor_offset || {},
      },
    };
  });

  return {
    ok: true,
    todoUpdates: updates.map((update) => ({
      id: update.id,
      fields: { ...update.fields, updated_at: now, updated_by: actorMemberId },
      before: beforeById.get(update.id),
    })),
  };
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
  const subscriptionIds = new Set(subscriptions.map((subscription) => subscription.id));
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
    if (!subscriptionIds.has(todo.subscription_id) || !activeTodoForGuideUpgrade(todo)) continue;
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
    const anchorRef = todo.anchor_ref || subscriptions.find((row) => row.id === todo.subscription_id)?.anchor_ref;
    const memberId = anchorRef?.owner_member_id || anchorRef?.member_id || todo.subject_member_id;
    const member = membersById.get(memberId);
    const anchorDate = member && resolveMemberAnchorDate(member, anchorRef?.kind || "birth_date", memberId);
    if (!anchorDate) throw new Error("incomplete_guide_anchor");
    const window = resolveWindow(anchorDate, item.schedule_rule, relativeOffsetComponents(todo));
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

function chainShiftConflictResult(todoIds) {
  const uniqueIds = [...new Set(todoIds)].sort();
  return {
    ok: false,
    reason: "stale_updated_at",
    conflictTodoIds: uniqueIds,
  };
}

module.exports = {
  isStrictCivilDate,
  validateChainIntent,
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
  resolveMemberAnchorDate,
  resolveWindow,
  planMemberAnchorRecalculation,
  planChainShiftCommit,
  selectShiftScope,
  scopedRevisions,
  sortChainCandidates,
  shiftedIntentForExisting,
  addShiftOffsets,
  validateShiftMode,
  SHIFT_MODES,
  planCriticalGuideUpgrade,
  toDate,
};