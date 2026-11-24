const {
  addCalendarComponents,
  civilNoon,
  componentsValue,
  isoDateString,
  isStrictCivilDate,
  resolveWindow,
  shiftInclusiveEnd,
} = require("./lifecycle-dates");
const { toDate } = require("./lifecycle-retention");

const SHIFT_MODES = ["soloRelative", "soloPinned", "chain"];

function validateShiftMode(mode) {
  if (!SHIFT_MODES.includes(mode)) throw new Error("invalid_shift_mode");
  return mode;
}

function normalizedOffset(value) {
  return value && typeof value === "object" && Object.keys(value).length ? value : null;
}

function addShiftOffsets(a = {}, b = {}) {
  // Persisted offsets carry only the date-component keys the client decoder and
  // Firestore rules accept; weekOfMonth folds into days (7 days per week).
  const weeks = componentsValue(a, "weekOfMonth", "week_of_month")
    + componentsValue(b, "weekOfMonth", "week_of_month");
  return {
    year: componentsValue(a, "year") + componentsValue(b, "year"),
    month: componentsValue(a, "month") + componentsValue(b, "month"),
    week_of_year: componentsValue(a, "weekOfYear", "week_of_year")
      + componentsValue(b, "weekOfYear", "week_of_year"),
    day: componentsValue(a, "day") + componentsValue(b, "day") + weeks * 7,
  };
}

function shiftedIntentForExisting(existingIntent, delta) {
  const intent = existingIntent || {};
  if (intent.kind === "pinned") {
    if (!isStrictCivilDate(intent.start) || !isStrictCivilDate(intent.end)) {
      throw new Error("invalid_existing_civil_date");
    }
    const start = addCalendarComponents(civilNoon(intent.start), delta);
    return {
      kind: "pinned",
      start: isoDateString(start),
      end: isoDateString(shiftInclusiveEnd(civilNoon(intent.end), delta, start)),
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
  const codepoint = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
  return [...candidates].sort((a, b) =>
    codepoint(String(a.window_start || ""), String(b.window_start || ""))
    || sortOrderOf(a) - sortOrderOf(b)
    || codepoint(String(a.id), String(b.id)));
}

function isWholeCalendarMonth(start, end) {
  return start.getUTCDate() === 1
    && isoDateString(end) === isoDateString(addCalendarComponents(addCalendarComponents(start, { month: 1 }), { day: -1 }));
}

function daysBetweenCivilDates(from, to) {
  return Math.round((civilNoon(to).getTime() - civilNoon(from).getTime()) / 86400000);
}

function replayGuideWindow(todo, offset, anchorDates) {
  const value = anchorDates[todo.id];
  if (!value || !todo.schedule_rule || typeof todo.schedule_rule !== "object") return null;
  const anchorDate = value instanceof Date ? value : civilNoon(value);
  if (Number.isNaN(anchorDate.getTime())) return null;
  return resolveWindow(anchorDate, todo.schedule_rule, offset);
}

// Only a window the anchor replay produced is replayed again. One stored under the base-month target alignment
// or from a pre-civil anchor does not reproduce, so it moves from where it is. A pinned bridge measures its offset
// from the replay baseline, so it always replays.
function replaysStoredWindow(todo, anchors) {
  if (todo.shift_intent?.kind === "pinned") return true;
  const stored = todo.shift_intent?.kind === "relativeOffset" ? todo.shift_intent.offset || {} : {};
  return replayGuideWindow(todo, stored, anchors)?.window_start === todo.window_start;
}

// ADR 0002: a Guide Todo whose anchor is not known yet (no subscription anchor, no birth_civil_date) shifts from
// its stored window as it did before anchors were stored. Only a subscription the anchor backfill could not
// reconcile is held back.
function anchorConflictTodoIds(todos = [], subscriptionsById = new Map()) {
  return todos.filter((todo) => subscriptionsById.get(todo.subscription_id)?.anchor_backfill === "conflict")
    .map((todo) => todo.id)
    .sort();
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

function dateFromWindowStart(todo) {
  if (!todo.window_start) return null;
  const date = civilNoon(todo.window_start);
  return Number.isNaN(date.getTime()) ? null : date;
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

// The server does not know the client's time zone, so a shift's "today" is the earliest civil date still current
// anywhere (UTC-12). A window ending before it has ended in every time zone.
function earliestCivilToday(now) {
  return isoDateString(new Date(now.getTime() - 12 * 3600000));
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
  anchorDates = {},
  now = new Date(),
  today = null,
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

  const isCustomTodo = (todo) => authoritative.length === 1 && !todo.guide_id && !todo.subscription_id;
  const updates = authoritative.map((todo) => {
    const currentStart = dateFromWindowStart(todo);
    const currentEnd = todo.window_end ? civilNoon(todo.window_end) : currentStart;
    if (!currentStart || !currentEnd || !isStrictCivilDate(todo.window_start) || !isStrictCivilDate(todo.window_end)
      || currentEnd < currentStart) {
      throw new Error("invalid_existing_civil_date");
    }
    let start = currentStart;
    let end = currentEnd;
    if (chainIntent.kind === "pinned" && todo.id === targetTodoId) {
      start = civilNoon(chainIntent.window_start);
      end = civilNoon(chainIntent.window_end);
    } else if (chainIntent.kind === "relativeOffset") {
      start = addCalendarComponents(currentStart, chainIntent.offset);
      // SR-075: a custom Todo keeps its window length in days, except a whole calendar month moved to a new start on
      // a 1st, which becomes the whole month of the new start (OD-2: any offset form, so iOS's day offset counts).
      // A Guide Todo shifts its end by the month rule (SR-042).
      if (!isCustomTodo(todo)) {
        end = shiftInclusiveEnd(currentEnd, chainIntent.offset, start);
      } else if (isWholeCalendarMonth(currentStart, currentEnd) && start.getUTCDate() === 1) {
        end = addCalendarComponents(addCalendarComponents(start, { month: 1 }), { day: -1 });
      } else {
        end = addCalendarComponents(currentEnd, { day: daysBetweenCivilDates(isoDateString(currentStart), isoDateString(start)) });
      }
    }
    let resultingIntent = chainIntent;
    if (chainIntent.kind === "pinned") {
      resultingIntent = {
        kind: "pinned",
        start: isoDateString(start),
        end: isoDateString(end),
        precision: todo.precision || "day",
      };
    } else if (isCustomTodo(todo)) {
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
      // A solo relative shift accumulates the stored offset exactly like a chain
      // shift; a pinned intent is still discarded (the row rejoins the schedule).
      const existing = todo.shift_intent?.kind === "relativeOffset" ? todo.shift_intent : null;
      resultingIntent = shiftedIntentForExisting(existing, chainIntent.offset);
    } else if (chainIntent.kind === "relativeOffset") {
      resultingIntent = shiftedIntentForExisting(todo.shift_intent, chainIntent.offset);
    }
    if (resultingIntent.kind === "relativeOffset") {
      const anchors = anchorDates && typeof anchorDates === "object" ? anchorDates : {};
      let nextOffset = resultingIntent.offset;
      const pinnedBridge = mode === "soloRelative"
        && todo.shift_intent?.kind === "pinned"
        && Boolean(replayGuideWindow(todo, {}, anchors));
      if (pinnedBridge) {
        const baseline = replayGuideWindow(todo, {}, anchors);
        nextOffset = addShiftOffsets({}, { day: daysBetweenCivilDates(baseline.window_start, isoDateString(start)) });
      }
      const replayed = replaysStoredWindow(todo, anchors) ? replayGuideWindow(todo, nextOffset, anchors) : null;
      resultingIntent = { kind: "relativeOffset", offset: nextOffset };
      if (replayed) {
        start = civilNoon(replayed.window_start);
        end = civilNoon(replayed.window_end);
      }
    }
    return {
      id: todo.id,
      fields: {
        window_start: isoDateString(start),
        window_end: isoDateString(end),
        precision: todo.precision || "day",
        shift_intent: resultingIntent,
        anchor_offset: resultingIntent.kind === "relativeOffset"
          ? (normalizedOffset(resultingIntent.offset) || null)
          : null,
      },
    };
  });

  if (today && updates.some((update) => update.fields.window_end < today)) {
    throw new Error("window_end_before_today");
  }

  return {
    ok: true,
    todoUpdates: updates.map((update) => ({
      id: update.id,
      fields: { ...update.fields, updated_at: now, updated_by: actorMemberId },
      before: beforeById.get(update.id),
    })),
  };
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
  SHIFT_MODES,
  validateShiftMode,
  addShiftOffsets,
  shiftedIntentForExisting,
  sortChainCandidates,
  scopedRevisions,
  selectShiftScope,
  dateFromWindowStart,
  validateChainIntent,
  earliestCivilToday,
  planChainShiftCommit,
  chainShiftConflictResult,
  anchorConflictTodoIds,
};
