const { addComponents, civilDate, isoDateString, isStrictCivilDate } = require("./lifecycle-dates");
const { addDays } = require("./lifecycle-retention");

const FAILED_PRECONDITION = 9;

function componentDuration(todo) {
  const duration = todo.schedule_rule?.window_duration ?? todo.schedule_rule?.windowDuration;
  return duration && typeof duration === "object" ? duration : null;
}

function classifyGuideWindowEnd(todo) {
  if (!todo || !todo.guide_id) return { kind: "notGuide" };
  const duration = componentDuration(todo);
  if (!duration) return { kind: "notComponent" };
  if (!isStrictCivilDate(todo.window_start) || !isStrictCivilDate(todo.window_end)) return { kind: "unmatched" };
  const start = civilDate(todo.window_start);
  const pastEnd = addComponents(start, duration);
  if (pastEnd <= start) return { kind: "emptyWindow" };
  const exclusiveEnd = isoDateString(pastEnd);
  const inclusiveEnd = isoDateString(addDays(pastEnd, -1));
  if (todo.window_end === inclusiveEnd) return { kind: "inclusive" };
  if (todo.window_end !== exclusiveEnd) return { kind: "unmatched" };
  const fields = { window_end: inclusiveEnd };
  const intent = todo.shift_intent;
  if (intent?.kind === "pinned" && intent.end === exclusiveEnd) {
    fields.shift_intent = { ...intent, end: inclusiveEnd };
  }
  return { kind: "exclusive", fields };
}

async function normalizeCreatedGuideTodo(snapshot, now = new Date()) {
  const result = classifyGuideWindowEnd(snapshot.data());
  if (result.kind !== "exclusive") return result;
  try {
    await snapshot.ref.update(
      { ...result.fields, updated_at: now, updated_by: "system" },
      { lastUpdateTime: snapshot.updateTime },
    );
  } catch (error) {
    if (error?.code === FAILED_PRECONDITION) return { kind: "changedSinceCreate" };
    throw error;
  }
  return result;
}

module.exports = { classifyGuideWindowEnd, normalizeCreatedGuideTodo };
