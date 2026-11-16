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

const MEMBER_BIRTH_KINDS = new Set(["birth_date", "due_date"]);

function civilNoon(civilDate) {
  return new Date(`${civilDate}T12:00:00.000Z`);
}

function todoAnchorOwner(todo) {
  return todo.anchor_ref?.owner_member_id || todo.anchor_ref?.member_id || null;
}

// ADR 0002: a birth or due date anchor is the Member's civil birth date; every other anchor is the one stored on
// the Guide subscription. A Timestamp is never read back as a civil day, so a missing value resolves to null.
function guideAnchorCivilDate({ kind, member, subscription }) {
  if (MEMBER_BIRTH_KINDS.has(kind)) {
    return isStrictCivilDate(member?.birth_civil_date) ? member.birth_civil_date : null;
  }
  const anchor = subscription?.anchor;
  if (!anchor || subscription.anchor_backfill === "conflict" || anchor.kind !== kind) return null;
  return isStrictCivilDate(anchor.date) ? anchor.date : null;
}

function guideAnchorDatesForTodos({ todos, membersById, subscriptionsById }) {
  const anchorDates = {};
  for (const todo of todos) {
    if (!todo.schedule_rule || !todo.anchor_ref) continue;
    const civilDate = guideAnchorCivilDate({
      kind: todo.anchor_ref.kind,
      member: membersById.get(todoAnchorOwner(todo)),
      subscription: subscriptionsById.get(todo.subscription_id),
    });
    if (civilDate) anchorDates[todo.id] = civilDate;
  }
  return anchorDates;
}

function subscriptionsWithGuideAnchor(subscriptions, membersById) {
  return subscriptions.filter((subscription) => guideAnchorCivilDate({
    kind: subscription.anchor_ref?.kind || "birth_date",
    member: membersById.get(subscription.subject_member_id),
    subscription,
  }));
}

function memberAnchorRecalculationGate(beforeMember = {}, afterMember = {}) {
  const civil = (member) => (isStrictCivilDate(member.birth_civil_date) ? member.birth_civil_date : null);
  const beforeCivil = civil(beforeMember);
  const afterCivil = civil(afterMember);
  const birthDateChanged = JSON.stringify(canonicalAnchorValue(beforeMember.birth_date))
    !== JSON.stringify(canonicalAnchorValue(afterMember.birth_date));
  if (beforeCivil === afterCivil) {
    if (!birthDateChanged) return { state: "ignored" };
    return { state: "skipped", reason: afterCivil ? "birth_civil_date_stale" : "birth_civil_date_missing" };
  }
  if (!afterCivil) return { state: "skipped", reason: "birth_civil_date_missing" };
  if (!beforeCivil && !birthDateChanged) return { state: "ignored", reason: "birth_civil_date_backfilled" };
  return { state: "run" };
}

// A school-entry anchor moves by the birth-year change, which keeps the user's entry-year adjustment.
function recalculatedSubscriptionAnchor(subscription, beforeMember = {}, afterMember = {}) {
  const anchor = subscription?.anchor;
  const afterCivil = afterMember.birth_civil_date;
  if (!anchor || subscription.anchor_backfill === "conflict"
    || !isStrictCivilDate(anchor.date) || !isStrictCivilDate(afterCivil)) return null;
  if (MEMBER_BIRTH_KINDS.has(anchor.kind)) return anchor.date === afterCivil ? null : { ...anchor, date: afterCivil };
  if (anchor.kind !== "school_entry_date" || !isStrictCivilDate(beforeMember.birth_civil_date)) return null;
  const years = Number(afterCivil.slice(0, 4)) - Number(beforeMember.birth_civil_date.slice(0, 4));
  if (!years) return null;
  const entryYear = Number(anchor.date.slice(0, 4)) + years;
  return { ...anchor, date: `${entryYear}${anchor.date.slice(4)}`, entry_year: entryYear };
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
  civilNoon,
  todoAnchorOwner,
  guideAnchorCivilDate,
  guideAnchorDatesForTodos,
  subscriptionsWithGuideAnchor,
  memberAnchorRecalculationGate,
  recalculatedSubscriptionAnchor,
  canonicalAnchorValue,
  canonicalAnchorSource,
  anchorFingerprint,
  anchorChanged,
  isTerminalMember,
  terminalMemberReason,
};
