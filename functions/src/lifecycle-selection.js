const { isoDateString, resolveMonthPortion, addComponents } = require("./lifecycle-dates");
const { isStrictCivilDate } = require("./lifecycle");

const KINDS = ["today", "tomorrow", "thisWeek", "nextWeek", "month"];
const PORTIONS = ["all", "early", "mid", "late", "date"];

function civilDate(value) {
  return new Date(`${value}T12:00:00.000Z`);
}

function resolveCustomSelection({ selection, today, firstWeekday, now = new Date() } = {}) {
  if (!selection || typeof selection !== "object" || Array.isArray(selection)
    || !KINDS.includes(selection.kind)) {
    throw new Error("invalid_selection");
  }
  if (!isStrictCivilDate(today)) throw new Error("invalid_today");
  const todayDate = civilDate(today);
  const nowCivilDate = civilDate(isoDateString(now));
  if (Math.abs(todayDate.getTime() - nowCivilDate.getTime()) > 2 * 86400000) {
    throw new Error("invalid_today");
  }
  if (!Number.isInteger(firstWeekday) || firstWeekday < 1 || firstWeekday > 7) {
    throw new Error("invalid_first_weekday");
  }

  if (selection.kind === "month") {
    const { year, month } = selection;
    if (!Number.isInteger(year) || year < 1970 || year > 9999
      || !Number.isInteger(month) || month < 1 || month > 12) {
      throw new Error("invalid_selection");
    }
    const portion = selection.portion == null ? "all" : selection.portion;
    if (!PORTIONS.includes(portion)) throw new Error("invalid_selection");
    const monthFirstDay = new Date(Date.UTC(year, month - 1, 1, 12));
    const lastDay = resolveMonthPortion(monthFirstDay, "late")[1];
    if (portion === "date") {
      const { day } = selection;
      if (!Number.isInteger(day) || day < 1 || day > lastDay.getUTCDate()) {
        throw new Error("invalid_selection");
      }
      const dayDate = new Date(Date.UTC(year, month - 1, day, 12));
      return { window_start: isoDateString(dayDate), window_end: isoDateString(dayDate), precision: "day" };
    }
    if (portion === "all") {
      return { window_start: isoDateString(monthFirstDay), window_end: isoDateString(lastDay), precision: "month" };
    }
    const [start, end] = resolveMonthPortion(monthFirstDay, portion);
    return { window_start: isoDateString(start), window_end: isoDateString(end), precision: "monthPortion" };
  }

  if (selection.kind === "today") {
    return { window_start: isoDateString(todayDate), window_end: isoDateString(todayDate), precision: "day" };
  }
  if (selection.kind === "tomorrow") {
    const tomorrow = addComponents(todayDate, { day: 1 });
    return { window_start: isoDateString(tomorrow), window_end: isoDateString(tomorrow), precision: "day" };
  }
  // Calendar.firstWeekday is 1=Sunday..7=Saturday; getUTCDay is 0=Sunday..6=Saturday.
  const weekStart = addComponents(todayDate, {
    day: -((todayDate.getUTCDay() - (firstWeekday - 1) + 7) % 7),
  });
  const start = selection.kind === "nextWeek" ? addComponents(weekStart, { day: 7 }) : weekStart;
  const end = addComponents(start, { day: 6 });
  return { window_start: isoDateString(start), window_end: isoDateString(end), precision: "week" };
}

const LEGACY_PRECISIONS = ["day", "week", "month"];

function resolveCustomWindow({
  selection, today, firstWeekday, windowStart, windowEnd, precision, hasDueAt = false, now = new Date(),
} = {}) {
  let resolved;
  if (selection != null) {
    resolved = resolveCustomSelection({ selection, today, firstWeekday, now });
    if (windowStart != null || windowEnd != null || precision != null) {
      if (windowStart !== resolved.window_start || windowEnd !== resolved.window_end
        || precision !== resolved.precision) throw new Error("invalid_selection_window");
    }
  } else {
    if (!isStrictCivilDate(windowStart) || !isStrictCivilDate(windowEnd) || windowStart > windowEnd) {
      throw new Error("invalid_pinned_window");
    }
    const legacyPrecision = precision === undefined ? "day" : precision;
    if (!LEGACY_PRECISIONS.includes(legacyPrecision)) throw new Error("invalid_precision");
    resolved = { window_start: windowStart, window_end: windowEnd, precision: legacyPrecision };
  }
  if (hasDueAt && resolved.precision !== "day") throw new Error("due_at_requires_day_precision");
  return resolved;
}

module.exports = {
  resolveCustomSelection,
  resolveCustomWindow,
};
