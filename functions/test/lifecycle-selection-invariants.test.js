const test = require("node:test");
const assert = require("node:assert/strict");
const { resolveCustomSelection, resolveCustomWindow } = require("../src/lifecycle-selection");

const YEARS = [1970, 2024, 2026, 2028, 2100, 9999];

function iso(date) {
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, "0")}-${String(date.getUTCDate()).padStart(2, "0")}`;
}

function civil(value) {
  return new Date(`${value}T12:00:00.000Z`);
}

function addDays(value, days) {
  const date = civil(value);
  date.setUTCDate(date.getUTCDate() + days);
  return iso(date);
}

function weekday(value) {
  return civil(value).getUTCDay();
}

function lastDayOf(year, month) {
  return new Date(Date.UTC(year, month, 0, 12)).getUTCDate();
}

function monthDate(year, month, day) {
  return `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

function resolve(selection, today, firstWeekday = 1) {
  return resolveCustomSelection({ selection, today, firstWeekday, now: civil(today) });
}

function weekStartByScan(today, firstWeekday) {
  for (let back = 0; back < 7; back += 1) {
    const candidate = addDays(today, -back);
    if (weekday(candidate) === firstWeekday - 1) return candidate;
  }
  throw new Error(`no week start for ${today} firstWeekday ${firstWeekday}`);
}

test("every firstWeekday picks the first matching weekday on or before today", () => {
  for (let offset = 0; offset < 14; offset += 1) {
    const today = addDays("2026-11-01", offset);
    for (let firstWeekday = 1; firstWeekday <= 7; firstWeekday += 1) {
      const label = `${today} firstWeekday ${firstWeekday}`;
      const week = resolve({ kind: "thisWeek" }, today, firstWeekday);
      assert.equal(week.window_start, weekStartByScan(today, firstWeekday), label);
      assert.equal(week.window_end, addDays(week.window_start, 6), label);
      assert.equal(week.precision, "week", label);
      assert.ok(week.window_start <= today && today <= week.window_end, label);

      const next = resolve({ kind: "nextWeek" }, today, firstWeekday);
      assert.equal(next.window_start, addDays(week.window_start, 7), label);
      assert.equal(next.window_end, addDays(next.window_start, 6), label);
      assert.equal(next.precision, "week", label);
    }
  }
});

test("thisWeek and nextWeek cross month and year boundaries without drifting", () => {
  const anchors = ["2026-11-30", "2026-12-01", "2026-12-31", "2027-01-01", "2028-02-29"];
  for (const today of anchors) {
    for (let firstWeekday = 1; firstWeekday <= 7; firstWeekday += 1) {
      const label = `${today} firstWeekday ${firstWeekday}`;
      const week = resolve({ kind: "thisWeek" }, today, firstWeekday);
      const next = resolve({ kind: "nextWeek" }, today, firstWeekday);
      assert.equal(week.window_start, weekStartByScan(today, firstWeekday), label);
      assert.equal(next.window_start, addDays(week.window_start, 7), label);
      assert.equal(weekday(week.window_start), firstWeekday - 1, label);
      assert.equal(weekday(next.window_start), firstWeekday - 1, label);
      assert.equal(week.window_end, addDays(week.window_start, 6), label);
      assert.equal(next.window_end, addDays(next.window_start, 6), label);
    }
  }
});

test("today and tomorrow stay single civil days across month, year, and leap edges", () => {
  const anchors = [
    "1970-01-01", "2026-02-28", "2026-11-30", "2026-12-31",
    "2027-01-01", "2028-02-28", "2028-02-29", "9999-12-30",
  ];
  for (const today of anchors) {
    const same = resolve({ kind: "today" }, today);
    assert.deepEqual(same, { window_start: today, window_end: today, precision: "day" }, today);
    const next = resolve({ kind: "tomorrow" }, today);
    assert.deepEqual(
      next,
      { window_start: addDays(today, 1), window_end: addDays(today, 1), precision: "day" },
      today,
    );
  }
});

test("month all covers the real first and last day of every month length", () => {
  for (const year of YEARS) {
    for (let month = 1; month <= 12; month += 1) {
      const label = `${year}-${month}`;
      const resolved = resolve({ kind: "month", year, month }, "2026-11-07");
      assert.deepEqual(resolved, {
        window_start: monthDate(year, month, 1),
        window_end: monthDate(year, month, lastDayOf(year, month)),
        precision: "month",
      }, label);
    }
  }
});

test("month portions are 1-10, 11-20, and 21 to the real month end", () => {
  const bands = { early: [1, 10], mid: [11, 20], late: [21, null] };
  for (const year of YEARS) {
    for (let month = 1; month <= 12; month += 1) {
      for (const [portion, [first, fixedLast]] of Object.entries(bands)) {
        const label = `${year}-${month}-${portion}`;
        const last = fixedLast ?? lastDayOf(year, month);
        assert.deepEqual(resolve({ kind: "month", year, month, portion }, "2026-11-07"), {
          window_start: monthDate(year, month, first),
          window_end: monthDate(year, month, last),
          precision: "monthPortion",
        }, label);
      }
    }
  }
});

test("month date accepts the first and last day and rejects the day after", () => {
  for (const year of YEARS) {
    for (let month = 1; month <= 12; month += 1) {
      const label = `${year}-${month}`;
      const last = lastDayOf(year, month);
      assert.deepEqual(resolve({ kind: "month", year, month, portion: "date", day: 1 }, "2026-11-07"), {
        window_start: monthDate(year, month, 1),
        window_end: monthDate(year, month, 1),
        precision: "day",
      }, label);
      assert.deepEqual(resolve({ kind: "month", year, month, portion: "date", day: last }, "2026-11-07"), {
        window_start: monthDate(year, month, last),
        window_end: monthDate(year, month, last),
        precision: "day",
      }, label);
      assert.throws(
        () => resolve({ kind: "month", year, month, portion: "date", day: last + 1 }, "2026-11-07"),
        { message: "invalid_selection" },
        label,
      );
    }
  }
});

test("every resolved window is well formed and its precision matches its kind", () => {
  const selections = [
    [{ kind: "today" }, "day"],
    [{ kind: "tomorrow" }, "day"],
    [{ kind: "thisWeek" }, "week"],
    [{ kind: "nextWeek" }, "week"],
    [{ kind: "month", year: 2028, month: 2 }, "month"],
    [{ kind: "month", year: 2028, month: 2, portion: "early" }, "monthPortion"],
    [{ kind: "month", year: 2028, month: 2, portion: "mid" }, "monthPortion"],
    [{ kind: "month", year: 2028, month: 2, portion: "late" }, "monthPortion"],
    [{ kind: "month", year: 2028, month: 2, portion: "date", day: 29 }, "day"],
  ];
  for (const [selection, precision] of selections) {
    for (let firstWeekday = 1; firstWeekday <= 7; firstWeekday += 1) {
      const resolved = resolve(selection, "2026-11-07", firstWeekday);
      const label = `${selection.kind} ${selection.portion ?? ""} firstWeekday ${firstWeekday}`;
      assert.equal(resolved.precision, precision, label);
      assert.ok(resolved.window_start <= resolved.window_end, label);
    }
  }
});

test("resolveCustomWindow returns the selection result when a selection is supplied", () => {
  const selections = [
    { kind: "today" },
    { kind: "thisWeek" },
    { kind: "month", year: 2028, month: 2, portion: "late" },
    { kind: "month", year: 2026, month: 2, portion: "date", day: 14 },
  ];
  for (const selection of selections) {
    const options = { selection, today: "2026-11-07", firstWeekday: 3, now: civil("2026-11-07") };
    const expected = resolveCustomSelection(options);
    const label = `${selection.kind} ${selection.portion ?? ""}`;
    assert.deepEqual(resolveCustomWindow(options), expected, label);
    assert.deepEqual(resolveCustomWindow({
      ...options,
      windowStart: expected.window_start,
      windowEnd: expected.window_end,
      precision: expected.precision,
    }), expected, label);
  }
});

test("resolveCustomWindow rejects a supplied window that disagrees with the selection", () => {
  const base = { selection: { kind: "today" }, today: "2026-11-07", firstWeekday: 1, now: civil("2026-11-07") };
  assert.throws(() => resolveCustomWindow({ ...base, windowStart: "2026-11-08" }), { message: "invalid_selection_window" });
  assert.throws(() => resolveCustomWindow({ ...base, windowEnd: "2026-11-08" }), { message: "invalid_selection_window" });
  assert.throws(() => resolveCustomWindow({ ...base, precision: "week" }), { message: "invalid_selection_window" });
});

test("resolveCustomWindow passes a pinned window through with a legacy precision", () => {
  const cases = [["day", "day"], ["week", "week"], ["month", "month"], [undefined, "day"]];
  for (const [precision, expected] of cases) {
    assert.deepEqual(resolveCustomWindow({
      windowStart: "2026-11-01", windowEnd: "2026-11-30", precision,
    }), { window_start: "2026-11-01", window_end: "2026-11-30", precision: expected }, String(precision));
  }
});

test("resolveCustomWindow rejects an invalid pinned window or precision", () => {
  assert.throws(() => resolveCustomWindow({ windowStart: "2026-11-30", windowEnd: "2026-11-01" }), { message: "invalid_pinned_window" });
  assert.throws(() => resolveCustomWindow({ windowStart: "2026-13-01", windowEnd: "2026-11-30" }), { message: "invalid_pinned_window" });
  assert.throws(() => resolveCustomWindow({ windowStart: "2026-11-01", windowEnd: "2026-11-30", precision: "monthPortion" }), { message: "invalid_precision" });
  assert.throws(() => resolveCustomWindow({ windowStart: "2026-11-01", windowEnd: "2026-11-30", precision: "year" }), { message: "invalid_precision" });
});

test("resolveCustomWindow requires day precision when dueAt is present", () => {
  assert.deepEqual(resolveCustomWindow({
    windowStart: "2026-11-07", windowEnd: "2026-11-07", hasDueAt: true,
  }), { window_start: "2026-11-07", window_end: "2026-11-07", precision: "day" });
  assert.throws(() => resolveCustomWindow({
    windowStart: "2026-11-01", windowEnd: "2026-11-30", precision: "month", hasDueAt: true,
  }), { message: "due_at_requires_day_precision" });
  assert.throws(() => resolveCustomWindow({
    selection: { kind: "thisWeek" }, today: "2026-11-07", firstWeekday: 1, hasDueAt: true,
    now: civil("2026-11-07"),
  }), { message: "due_at_requires_day_precision" });
});
