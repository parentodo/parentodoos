const ARCHIVE_RETENTION_DAYS = 30;
const ACTIVE_TODO_STATUSES = new Set(["pending", "done", "skipped"]);
const ANCHOR_FIELDS = ["birth_date", "is_born", "anchors"];
const FAMILY_HARD_DELETE_SUBCOLLECTIONS = [
  "members",
  "todos",
  "activities",
  "guideSubscriptions",
  "invites",
  "guides",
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

function archiveFields(previousStatus, now) {
  if (!ACTIVE_TODO_STATUSES.has(previousStatus)) {
    throw new Error(`Cannot archive non-recoverable todo status: ${previousStatus}`);
  }
  return {
    status: "archived",
    archived_at: null,
    archived_by: null,
    deleted_at: null,
    completed_at: null,
    completed_by: null,
    pending_purge_at: addDays(now, ARCHIVE_RETENTION_DAYS),
    previous_status: previousStatus,
    updated_at: now,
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

function componentsValue(components, camelName, snakeName = null) {
  if (!components || typeof components !== "object") return 0;
  if (typeof components[camelName] === "number") return components[camelName];
  if (snakeName && typeof components[snakeName] === "number") return components[snakeName];
  return 0;
}

function addComponents(date, components = {}) {
  const next = new Date(Date.UTC(
    date.getUTCFullYear(),
    date.getUTCMonth(),
    date.getUTCDate(),
    12,
    0,
    0,
    0,
  ));
  const years = componentsValue(components, "year");
  const months = componentsValue(components, "month");
  const weeks = componentsValue(components, "weekOfYear", "week_of_year")
    + componentsValue(components, "weekOfMonth", "week_of_month");
  const days = componentsValue(components, "day");
  if (years) next.setUTCFullYear(next.getUTCFullYear() + years);
  if (months) next.setUTCMonth(next.getUTCMonth() + months);
  if (weeks || days) next.setUTCDate(next.getUTCDate() + weeks * 7 + days);
  return next;
}

function isoDateString(date) {
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, "0")}-${String(date.getUTCDate()).padStart(2, "0")}`;
}

function resolveMonthPortion(baseDate, portion) {
  const year = baseDate.getUTCFullYear();
  const month = baseDate.getUTCMonth();
  if (portion === "early") {
    return [new Date(Date.UTC(year, month, 1, 12)), new Date(Date.UTC(year, month, 10, 12))];
  }
  if (portion === "mid") {
    return [new Date(Date.UTC(year, month, 11, 12)), new Date(Date.UTC(year, month, 20, 12))];
  }
  if (portion === "late") {
    return [new Date(Date.UTC(year, month, 21, 12)), new Date(Date.UTC(year, month + 1, 0, 12))];
  }
  return [baseDate, baseDate];
}

function alignTarget(baseDate, target) {
  if (!target || typeof target !== "object") return baseDate;
  const month = componentsValue(target, "month");
  const day = componentsValue(target, "day");
  const weekOfMonth = componentsValue(target, "weekOfMonth", "week_of_month");
  const next = new Date(baseDate.getTime());
  if (month > 0) next.setUTCMonth(month - 1);
  if (day > 0) next.setUTCDate(day);
  if (weekOfMonth > 0) {
    next.setUTCDate(1 + (weekOfMonth - 1) * 7);
  }
  return next;
}

function precisionForWindowDuration(windowDuration) {
  if (windowDuration == null) return "day";
  if (["early", "mid", "late"].includes(windowDuration)) return "monthPortion";
  if (componentsValue(windowDuration, "year") > 0) return "year";
  if (componentsValue(windowDuration, "month") > 0) return "month";
  const weeks = componentsValue(windowDuration, "weekOfYear", "week_of_year")
    + componentsValue(windowDuration, "weekOfMonth", "week_of_month");
  const days = componentsValue(windowDuration, "day");
  if (weeks > 0 || days === 7) return "week";
  return days > 0 ? "period" : "day";
}

function resolveWindow(anchorDate, scheduleRule, deltaDays = 0) {
  const base = alignTarget(addComponents(anchorDate, scheduleRule.distance || {}), scheduleRule.target);
  const duration = scheduleRule.windowDuration || scheduleRule.window_duration;
  let start = base;
  let end = base;
  if (["early", "mid", "late"].includes(duration)) {
    [start, end] = resolveMonthPortion(base, duration);
  } else if (duration && typeof duration === "object") {
    end = addComponents(base, duration);
  }
  if (deltaDays) {
    start = addDays(start, deltaDays);
    end = addDays(end, deltaDays);
  }
  return {
    window_start: isoDateString(start),
    window_end: isoDateString(end),
    precision: precisionForWindowDuration(duration),
  };
}

function anchorFromAnchors(member, kind, memberId) {
  const anchors = Array.isArray(member.anchors) ? member.anchors : [];
  const row = anchors.find((anchor) => anchor && anchor.kind === kind && (!anchor.member_id || anchor.member_id === memberId));
  return row ? toDate(row.date) : null;
}

function resolveMemberAnchorDate(member, kind, memberId) {
  const explicit = anchorFromAnchors(member, kind, memberId);
  if (explicit) return explicit;
  if (kind === "birth_date" || kind === "due_date") return toDate(member.birth_date);
  if (kind === "school_entry_date") {
    const schoolEntry = toDate(member.school_entry_date);
    if (schoolEntry) return schoolEntry;
    const birthDate = toDate(member.birth_date);
    if (!birthDate) return null;
    return new Date(Date.UTC(birthDate.getUTCFullYear() + 7, 2, 1, 12));
  }
  return null;
}

function anchorChanged(before = {}, after = {}) {
  return ANCHOR_FIELDS.some((field) => JSON.stringify(before[field] ?? null) !== JSON.stringify(after[field] ?? null));
}

function relativeOffsetDays(todo) {
  const intent = todo.shift_intent || {};
  if (intent.kind !== "relativeOffset") return 0;
  return componentsValue(intent.offset, "day");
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
      const window = resolveWindow(anchorDate, todo.schedule_rule, relativeOffsetDays(todo));
      return [{
        id: todo.id,
        fields: {
          ...window,
          anchor_ref: { ...todo.anchor_ref, owner_member_id: todo.anchor_ref.owner_member_id || memberId },
          anchor_offset: todo.anchor_offset || todo.shift_intent?.offset || {},
          updated_at: now,
          updated_by: "system",
        },
      }];
    })
    .sort((a, b) => a.id.localeCompare(b.id));
}

function intervalDays(components) {
  return componentsValue(components, "day")
    + componentsValue(components, "weekOfYear", "week_of_year") * 7
    + componentsValue(components, "weekOfMonth", "week_of_month") * 7;
}

function addCalendarComponents(date, components = {}) {
  const next = new Date(date.getTime());
  const year = next.getUTCFullYear() + componentsValue(components, "year");
  const month = next.getUTCMonth() + componentsValue(components, "month");
  const day = next.getUTCDate();
  next.setUTCDate(1);
  next.setUTCFullYear(year);
  next.setUTCMonth(month);
  const lastDay = new Date(Date.UTC(next.getUTCFullYear(), next.getUTCMonth() + 1, 0, 12)).getUTCDate();
  next.setUTCDate(Math.min(day, lastDay));
  next.setUTCDate(next.getUTCDate()
    + componentsValue(components, "weekOfYear", "week_of_year") * 7
    + componentsValue(components, "weekOfMonth", "week_of_month") * 7
    + componentsValue(components, "day"));
  return next;
}

function dateFromWindowStart(todo) {
  if (!todo.window_start) return null;
  const date = new Date(`${todo.window_start}T12:00:00.000Z`);
  return Number.isNaN(date.getTime()) ? null : date;
}

function validateMinIntervalChain(todos = []) {
  const sorted = [...todos].sort((a, b) => (a.sort_order ?? 0) - (b.sort_order ?? 0));
  const violations = [];
  for (let index = 1; index < sorted.length; index += 1) {
    const todo = sorted[index];
    const previous = sorted[index - 1];
    const minInterval = todo.schedule_rule?.minIntervalFromPrevious
      || todo.schedule_rule?.min_interval_from_previous;
    const previousDate = dateFromWindowStart(previous);
    const currentDate = dateFromWindowStart(todo);
    if (!previousDate || !currentDate) continue;
    const requiredDate = addCalendarComponents(previousDate, minInterval);
    if (currentDate.getTime() < requiredDate.getTime()) {
      violations.push({
        todoId: todo.id,
        previousTodoId: previous.id,
        requiredDays: Math.ceil((requiredDate.getTime() - previousDate.getTime()) / 86400000),
        actualDays: Math.floor((currentDate.getTime() - previousDate.getTime()) / 86400000),
      });
    }
  }
  return violations;
}

function planChainShiftCommit({ beforeTodos = [], updates = [], actorMemberId = "system", now = new Date() }) {
  const allowedCivil = /^\d{4}-\d{2}-\d{2}$/;
  const allowedFields = new Set(["window_start", "window_end", "precision", "shift_intent", "anchor_offset"]);
  const validFields = (fields) => {
    if (!fields || typeof fields !== "object" || Array.isArray(fields)) return false;
    if (Object.prototype.hasOwnProperty.call(fields, "window_start")
      && (typeof fields.window_start !== "string" || !allowedCivil.test(fields.window_start))) return false;
    if (Object.prototype.hasOwnProperty.call(fields, "window_end")
      && (typeof fields.window_end !== "string" || !allowedCivil.test(fields.window_end))) return false;
    if (Object.prototype.hasOwnProperty.call(fields, "precision")
      && !["day", "week", "period", "month", "monthPortion", "year"].includes(fields.precision)) return false;
    if (Object.prototype.hasOwnProperty.call(fields, "shift_intent")) {
      const intent = fields.shift_intent;
      if (!intent || typeof intent !== "object" || !["none", "relativeOffset", "pinned"].includes(intent.kind)) return false;
      if (intent.kind === "pinned" && (!allowedCivil.test(intent.window_start) || !allowedCivil.test(intent.window_end))) return false;
    }
    if (Object.prototype.hasOwnProperty.call(fields, "anchor_offset")) {
      if (!fields.anchor_offset || typeof fields.anchor_offset !== "object"
        || Object.values(fields.anchor_offset).some((value) => !Number.isInteger(value))) return false;
    }
    return true;
  };
  if (!Array.isArray(updates) || !updates.length) throw new Error("updates_required");
  const ids = new Set(beforeTodos.map((todo) => todo.id));
  const updateIds = new Set(updates.map((update) => update.id));
  if (ids.size !== updateIds.size || [...ids].some((id) => !updateIds.has(id))) throw new Error("incomplete_chain_scope");
  for (const update of updates) {
    if (!update || typeof update.id !== "string" || !update.expected_updated_at) throw new Error("expected_updated_at_required");
    if (!update.fields || Object.keys(update.fields).some((field) => !allowedFields.has(field)) || !validFields(update.fields)) throw new Error("disallowed_shift_field");
  }
  const beforeById = new Map(beforeTodos.map((todo) => [todo.id, todo]));
  const stale = [];
  const merged = beforeTodos.map((todo) => {
    const update = updates.find((row) => row.id === todo.id);
    if (!update) return todo;
    if (update.expected_updated_at) {
      const expected = toDate(update.expected_updated_at);
      const actual = toDate(todo.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) stale.push(todo.id);
    }
    return { ...todo, ...(update.fields || {}) };
  });
  if (stale.length) {
    return chainShiftConflictResult(stale, beforeTodos, actorMemberId, now);
  }
  const violations = validateMinIntervalChain(merged.filter((todo) => ACTIVE_TODO_STATUSES.has(todo.status)));
  if (violations.length) {
    return chainShiftConflictResult(violations.map((row) => row.todoId), beforeTodos, actorMemberId, now, violations);
  }
  return {
    ok: true,
    todoUpdates: updates.filter((update) => Object.keys(update.fields || {}).length > 0).map((update) => ({
      id: update.id,
      fields: {
        ...(update.fields || {}),
        updated_at: now,
        updated_by: actorMemberId,
      },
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
  const subscriptionUpdates = subscriptions.map((subscription) => ({
    id: subscription.id,
    fields: {
      pending_upgrade_to: toVersion,
      pending_upgrade_hash: guide.hash || guide.guide_hash || null,
      updated_at: now,
    },
  })).sort((a, b) => a.id.localeCompare(b.id));

  const todoUpdates = [];
  for (const todo of todos) {
    if (!subscriptionIds.has(todo.subscription_id) || !activeTodoForGuideUpgrade(todo)) continue;
    const item = itemsById.get(todo.source_guide_item_id);
    if (!item || !item.schedule_rule) throw new Error("incomplete_guide_payload");
    const anchorRef = todo.anchor_ref || subscriptions.find((row) => row.id === todo.subscription_id)?.anchor_ref;
    const memberId = anchorRef?.owner_member_id || anchorRef?.member_id || todo.subject_member_id;
    const member = membersById.get(memberId);
    const anchorDate = member && resolveMemberAnchorDate(member, anchorRef?.kind || "birth_date", memberId);
    if (!anchorDate) throw new Error("incomplete_guide_anchor");
    const window = resolveWindow(anchorDate, item.schedule_rule, relativeOffsetDays(todo));
    todoUpdates.push({
      id: todo.id,
      ref: todo.ref,
      before: todo,
      fields: {
        title: item.title || todo.title,
        task_type: item.task_type ?? item.taskType ?? todo.task_type ?? null,
        schedule_rule: item.schedule_rule,
        pending_guide_version: toVersion,
        pending_guide_hash: guide.hash || guide.guide_hash || null,
        sort_order: item.sort_order,
        ...window,
        updated_at: now,
        updated_by: "system",
      },
    });
  }
  todoUpdates.sort((a, b) => a.id.localeCompare(b.id));

  const activitiesBySubscription = new Map();
  for (const update of todoUpdates) {
    const key = update.before.subscription_id;
    const row = activitiesBySubscription.get(key) || [];
    row.push(update);
    activitiesBySubscription.set(key, row);
  }
  const activities = [...activitiesBySubscription.values()].map((updates) => ({
    action: ".guideUpgradePrepared",
    created_by: "system",
    target_todo_ids: updates.map((update) => update.id).sort(),
    before_snapshot: updates.map((update) => update.before),
    after_snapshot: updates.map((update) => ({ ...update.before, ...update.fields })),
    previous_status: null,
    created_at: now,
  }));

  return { subscriptionUpdates, todoUpdates, activities };
}
function planLegacyDocumentAliasReconciliation(before = {}, after = {}, now = new Date()) {
  const forbidden = ["window_start", "window_end", "schedule_rule", "shift_intent", "anchor_ref", "anchor_offset", "chain_id"];
  if (forbidden.some((field) => JSON.stringify(before[field] ?? null) !== JSON.stringify(after[field] ?? null))) {
    return { reconcile: false, quarantine: true, noOp: false, reason: "schedule_delta_rejected" };
  }
  const subscribedAt = after.subscribed_at ?? before.subscribed_at;
  const startedAt = after.started_at ?? before.started_at;
  if (subscribedAt != null && startedAt != null && JSON.stringify(subscribedAt) !== JSON.stringify(startedAt)) {
    return { reconcile: false, quarantine: true, noOp: false, reason: "alias_mismatch" };
  }
  return {
    reconcile: subscribedAt != null || startedAt != null,
    quarantine: false,
    noOp: subscribedAt == null && startedAt == null,
    fields: { subscribed_at: subscribedAt ?? startedAt, started_at: subscribedAt ?? startedAt },
    updated_at: now,
  };
}

function chainShiftConflictResult(todoIds, beforeTodos, actorMemberId, now, violations = []) {
  const uniqueIds = [...new Set(todoIds)].sort();
  return {
    ok: false,
    reason: violations.length ? "min_interval" : "stale_updated_at",
    violations,
    activity: {
      action: ".chainShiftConflict",
      created_by: actorMemberId,
      target_todo_ids: uniqueIds,
      before_snapshot: beforeTodos.filter((todo) => uniqueIds.includes(todo.id)),
      after_snapshot: [],
      previous_status: null,
      created_at: now,
    },
  };
}

module.exports = {
  ARCHIVE_RETENTION_DAYS,
  ACTIVE_TODO_STATUSES,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  addDays,
  archiveFields,
  isExpiredArchivedTodo,
  planExpiredTodoPurge,
  candidateFamilyHardDeleteUserIds,
  familyHardDeleteEligibility,
  planFamilyHardDelete,
  planMemberHardDeleteCascade,
  anchorChanged,
  resolveMemberAnchorDate,
  resolveWindow,
  planMemberAnchorRecalculation,
  validateMinIntervalChain,
  planChainShiftCommit,
  planCriticalGuideUpgrade,
  planLegacyDocumentAliasReconciliation,
  toDate,
};
