const {
  addCalendarComponents, addComponents, alignTarget, civilNoon, isoDateString, isStrictCivilDate, resolveWindow,
} = require("./lifecycle-dates");
const { relativeOffsetComponents } = require("./lifecycle");
const { addDays } = require("./lifecycle-retention");

const FAILED_PRECONDITION = 9;

function componentDuration(todo) {
  const duration = todo.schedule_rule?.window_duration ?? todo.schedule_rule?.windowDuration;
  return duration && typeof duration === "object" ? duration : null;
}

// resolveWindow's component branch before ADR 0001 (800c134): the stored end was
// the shifted day after the window, not its last day.
function legacyComponentWindowEnd(anchorDate, rule, duration, offset) {
  const base = alignTarget(addComponents(anchorDate, rule.distance || {}), rule.target);
  return isoDateString(addCalendarComponents(addComponents(base, duration), offset));
}

function unshiftedEnds(todo, duration) {
  const pastEnd = addComponents(civilNoon(todo.window_start), duration);
  return { exclusive: isoDateString(pastEnd), inclusive: isoDateString(addDays(pastEnd, -1)) };
}

function anchoredEnds(todo, duration, offset, anchorDate) {
  if (!anchorDate) return null;
  const window = resolveWindow(anchorDate, todo.schedule_rule, offset);
  if (window.window_start !== todo.window_start) return null;
  return { exclusive: legacyComponentWindowEnd(anchorDate, todo.schedule_rule, duration, offset), inclusive: window.window_end };
}

// The content check (end == start + duration) only holds for an unshifted window: a
// shift can move the start into a month of another length. A shifted window is
// recomputed from its anchor with the legacy and current formulas instead.
function classifyGuideWindowEnd(todo, anchorDate = null) {
  if (!todo || !todo.guide_id) return { kind: "notGuide" };
  const duration = componentDuration(todo);
  if (!duration) return { kind: "notComponent" };
  if (todo.shift_intent?.kind === "pinned") return { kind: "pinned" };
  if (!isStrictCivilDate(todo.window_start) || !isStrictCivilDate(todo.window_end)) return { kind: "unmatched" };
  const offset = relativeOffsetComponents(todo);
  const ends = Object.values(offset).some(Boolean)
    ? anchoredEnds(todo, duration, offset, anchorDate)
    : unshiftedEnds(todo, duration);
  if (!ends) return { kind: "unmatched" };
  if (ends.exclusive <= todo.window_start) return { kind: "emptyWindow" };
  if (todo.window_end === ends.inclusive) return { kind: "inclusive" };
  if (todo.window_end === ends.exclusive) return { kind: "exclusive", fields: { window_end: ends.inclusive } };
  return { kind: "unmatched" };
}

// F15: a write after create (a status change, say) does not stop the trim; a moved or pinned window does.
async function normalizeCreatedGuideTodo(snapshot, now = new Date()) {
  const created = snapshot.data();
  const result = classifyGuideWindowEnd(created);
  if (result.kind !== "exclusive") return result;
  let updateTime = snapshot.updateTime;
  let attemptAt = now;
  for (;;) {
    try {
      await snapshot.ref.update({ ...result.fields, updated_at: attemptAt, updated_by: "system" }, { lastUpdateTime: updateTime });
      return result;
    } catch (error) {
      if (error?.code !== FAILED_PRECONDITION) throw error;
    }
    const current = await snapshot.ref.get();
    const data = current.exists ? current.data() : null;
    if (!data
      || data.window_start !== created.window_start
      || data.window_end !== created.window_end
      || classifyGuideWindowEnd(data).kind !== "exclusive") {
      return { kind: "changedSinceCreate" };
    }
    updateTime = current.updateTime;
    // A retry is dated at its re-read, never before the write it retries over.
    attemptAt = current.readTime.toDate();
  }
}

module.exports = { classifyGuideWindowEnd, normalizeCreatedGuideTodo };