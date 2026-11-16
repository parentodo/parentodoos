const { digest } = require("./lifecycle-operations");
const {
  ANCHOR_FIELDS,
  toDate,
  addDays,
} = require("./lifecycle-retention");

function componentsValue(components, camelName, snakeName = null) {
  if (!components || typeof components !== "object") return 0;
  if (typeof components[camelName] === "number") return components[camelName];
  if (snakeName && typeof components[snakeName] === "number") return components[snakeName];
  return 0;
}

function addComponents(date, components = {}) {
  return addCalendarComponents(date, components);
}

function isoDateString(date) {
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, "0")}-${String(date.getUTCDate()).padStart(2, "0")}`;
}

function isStrictCivilDate(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T12:00:00.000Z`);
  return !Number.isNaN(date.getTime()) && isoDateString(date) === value;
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

function utcNoon(year, monthIndex, day) {
  return new Date(Date.UTC(year, monthIndex, day, 12));
}

// Mirrors Calendar.nextDate(after: base - 1 day, matching: target, .nextTime) on the iOS creation path:
// the first matching day on or after the base. A day the month lacks matches the next month's 1st.
function nextMatchingDay(baseDate, day, month) {
  for (let offset = -1; offset < 30; offset += 1) {
    const first = utcNoon(baseDate.getUTCFullYear(), baseDate.getUTCMonth() + offset, 1);
    if (month > 0 && first.getUTCMonth() !== month - 1) continue;
    const lastDay = utcNoon(first.getUTCFullYear(), first.getUTCMonth() + 1, 0).getUTCDate();
    let candidate = first;
    if (day > 0) {
      candidate = day <= lastDay
        ? utcNoon(first.getUTCFullYear(), first.getUTCMonth(), day)
        : utcNoon(first.getUTCFullYear(), first.getUTCMonth() + 1, 1);
    }
    if (candidate >= baseDate) return candidate;
  }
  return baseDate;
}

// Week 1 starts on the 1st; later weeks start on Monday (the iOS resolver's firstWeekday 2).
function nextWeekOfMonthStart(baseDate, weekOfMonth) {
  for (let offset = 0; offset < 24; offset += 1) {
    const first = utcNoon(baseDate.getUTCFullYear(), baseDate.getUTCMonth() + offset, 1);
    const firstMonday = 1 + ((8 - first.getUTCDay()) % 7 || 7);
    const start = weekOfMonth === 1
      ? first
      : utcNoon(first.getUTCFullYear(), first.getUTCMonth(), firstMonday + (weekOfMonth - 2) * 7);
    if (start.getUTCMonth() === first.getUTCMonth() && start >= baseDate) return start;
  }
  return baseDate;
}

function alignTarget(baseDate, target) {
  if (!target || typeof target !== "object") return baseDate;
  const month = componentsValue(target, "month");
  const day = componentsValue(target, "day");
  const weekOfMonth = componentsValue(target, "weekOfMonth", "week_of_month");
  if (weekOfMonth > 0) return nextWeekOfMonthStart(baseDate, weekOfMonth);
  if (month > 0 || day > 0) return nextMatchingDay(baseDate, day, month);
  return baseDate;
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

function civilDate(value) {
  return new Date(`${value}T12:00:00.000Z`);
}

function shiftInclusiveEnd(end, offset, shiftedStart) {
  const shifted = addDays(addCalendarComponents(addDays(end, 1), offset), -1);
  return shifted < shiftedStart ? shiftedStart : shifted;
}

function resolveWindow(anchorDate, scheduleRule, deltaDays = 0) {
  const base = alignTarget(addComponents(anchorDate, scheduleRule.distance || {}), scheduleRule.target);
  const duration = scheduleRule.windowDuration || scheduleRule.window_duration;
  const delta = deltaDays && typeof deltaDays === "object" ? deltaDays : null;
  const dayDelta = typeof deltaDays === "number" ? deltaDays : 0;
  let start = base;
  let end = base;
  if (["early", "mid", "late"].includes(duration)) {
    const monthDelta = delta ? { year: componentsValue(delta, "year"), month: componentsValue(delta, "month") } : {};
    [start, end] = resolveMonthPortion(addCalendarComponents(base, monthDelta), duration);
    const dayShift = delta
      ? componentsValue(delta, "day")
        + (componentsValue(delta, "weekOfYear", "week_of_year")
          + componentsValue(delta, "weekOfMonth", "week_of_month")) * 7
      : dayDelta;
    if (dayShift) {
      start = addDays(start, dayShift);
      end = addDays(end, dayShift);
    }
  } else {
    let pastEnd = duration && typeof duration === "object" ? addComponents(base, duration) : null;
    if (deltaDays) {
      const shift = (date) => (typeof deltaDays === "object" ? addCalendarComponents(date, deltaDays) : addDays(date, deltaDays));
      start = shift(start);
      pastEnd = pastEnd && shift(pastEnd);
    }
    end = pastEnd && pastEnd > start ? addDays(pastEnd, -1) : start;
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
  if (kind === "birth_date") return toDate(member.birth_date) || explicit;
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

function canonicalAnchorValue(value) {
  const date = toDate(value);
  if (date) return date.toISOString();
  if (Array.isArray(value)) return value.map(canonicalAnchorValue);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.keys(value).sort().map((key) => [key, canonicalAnchorValue(value[key])]));
  }
  return value ?? null;
}

function canonicalAnchorSource(member = {}) {
  return Object.fromEntries(ANCHOR_FIELDS.map((field) => [field, canonicalAnchorValue(member[field])]));
}

function anchorFingerprint(member = {}) {
  return digest(canonicalAnchorSource(member));
}

function anchorChanged(before = {}, after = {}) {
  return anchorFingerprint(before) !== anchorFingerprint(after);
}

function isTerminalMember(member = {}) {
  return member.deleted_at != null || member.archived_at != null;
}

function terminalMemberReason(member) {
  if (!member) return "member_missing";
  if (member.deleted_at != null) return "member_deleted";
  if (member.archived_at != null) return "member_archived";
  return null;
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


module.exports = {
  civilDate,
  shiftInclusiveEnd,
  addCalendarComponents,
  componentsValue,
  addComponents,
  isoDateString,
  isStrictCivilDate,
  resolveMonthPortion,
  alignTarget,
  precisionForWindowDuration,
  resolveWindow,
  anchorFromAnchors,
  resolveMemberAnchorDate,
  canonicalAnchorValue,
  canonicalAnchorSource,
  anchorFingerprint,
  anchorChanged,
  isTerminalMember,
  terminalMemberReason,
};
