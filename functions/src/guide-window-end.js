const { addComponents, isoDateString, isStrictCivilDate } = require("./lifecycle-dates");

function civilDate(value) {
  return new Date(`${value}T12:00:00.000Z`);
}

function componentDuration(todo) {
  const duration = todo.schedule_rule?.window_duration ?? todo.schedule_rule?.windowDuration;
  return duration && typeof duration === "object" ? duration : null;
}

// ADR 0001: a Guide window from a date-component duration ends on its last covered day.
// Old clients stored start + duration; that end is unambiguous because the inclusive
// end of a non-empty window is always one day earlier.
function classifyGuideWindowEnd(todo) {
  if (!todo || !todo.guide_id) return { kind: "notGuide" };
  const duration = componentDuration(todo);
  if (!duration) return { kind: "notComponent" };
  if (!isStrictCivilDate(todo.window_start) || !isStrictCivilDate(todo.window_end)) return { kind: "unmatched" };
  const start = civilDate(todo.window_start);
  const pastEnd = addComponents(start, duration);
  if (pastEnd <= start) return { kind: "notComponent" };
  const exclusiveEnd = isoDateString(pastEnd);
  const inclusiveEnd = isoDateString(new Date(pastEnd.getTime() - 86400000));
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
  if (result.kind === "exclusive") {
    await snapshot.ref.update({ ...result.fields, updated_at: now, updated_by: "system" });
  }
  return result;
}

module.exports = { classifyGuideWindowEnd, normalizeCreatedGuideTodo };
