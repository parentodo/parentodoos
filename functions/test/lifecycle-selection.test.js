const test = require("node:test");
const assert = require("node:assert/strict");
const { resolveCustomSelection, resolveCustomWindow } = require("../src/lifecycle-selection");

const NOW = new Date("2026-11-07T12:00:00.000Z");
const TODAY = "2026-11-07";

function resolve(selection, options = {}) {
  return resolveCustomSelection({ selection, today: TODAY, firstWeekday: 1, now: NOW, ...options });
}

test("every selection row resolves to its expected civil window and precision", () => {
  const cases = [
    { name: "today", selection: { kind: "today" }, firstWeekday: 1,
      expected: { window_start: "2026-11-07", window_end: "2026-11-07", precision: "day" } },
    { name: "tomorrow", selection: { kind: "tomorrow" }, firstWeekday: 1,
      expected: { window_start: "2026-11-08", window_end: "2026-11-08", precision: "day" } },
    { name: "thisWeek sunday-first", selection: { kind: "thisWeek" }, firstWeekday: 1,
      expected: { window_start: "2026-11-01", window_end: "2026-11-07", precision: "week" } },
    { name: "thisWeek monday-first", selection: { kind: "thisWeek" }, firstWeekday: 2,
      expected: { window_start: "2026-11-02", window_end: "2026-11-08", precision: "week" } },
    { name: "nextWeek sunday-first", selection: { kind: "nextWeek" }, firstWeekday: 1,
      expected: { window_start: "2026-11-08", window_end: "2026-11-14", precision: "week" } },
    { name: "nextWeek monday-first", selection: { kind: "nextWeek" }, firstWeekday: 2,
      expected: { window_start: "2026-11-09", window_end: "2026-11-15", precision: "week" } },
    { name: "thisWeek friday-first", selection: { kind: "thisWeek" }, firstWeekday: 6,
      expected: { window_start: "2026-11-06", window_end: "2026-11-12", precision: "week" } },
    { name: "nextWeek friday-first", selection: { kind: "nextWeek" }, firstWeekday: 6,
      expected: { window_start: "2026-11-13", window_end: "2026-11-19", precision: "week" } },
    { name: "thisWeek saturday-first", selection: { kind: "thisWeek" }, firstWeekday: 7,
      expected: { window_start: "2026-11-07", window_end: "2026-11-13", precision: "week" } },
    { name: "nextWeek saturday-first", selection: { kind: "nextWeek" }, firstWeekday: 7,
      expected: { window_start: "2026-11-14", window_end: "2026-11-20", precision: "week" } },
    { name: "month all (portion omitted)", selection: { kind: "month", year: 2026, month: 2 }, firstWeekday: 1,
      expected: { window_start: "2026-02-01", window_end: "2026-02-28", precision: "month" } },
    { name: "month all (explicit)", selection: { kind: "month", year: 2026, month: 2, portion: "all" }, firstWeekday: 1,
      expected: { window_start: "2026-02-01", window_end: "2026-02-28", precision: "month" } },
    { name: "month early", selection: { kind: "month", year: 2026, month: 2, portion: "early" }, firstWeekday: 1,
      expected: { window_start: "2026-02-01", window_end: "2026-02-10", precision: "monthPortion" } },
    { name: "month mid", selection: { kind: "month", year: 2026, month: 2, portion: "mid" }, firstWeekday: 1,
      expected: { window_start: "2026-02-11", window_end: "2026-02-20", precision: "monthPortion" } },
    { name: "month late", selection: { kind: "month", year: 2026, month: 2, portion: "late" }, firstWeekday: 1,
      expected: { window_start: "2026-02-21", window_end: "2026-02-28", precision: "monthPortion" } },
    { name: "month date", selection: { kind: "month", year: 2026, month: 2, portion: "date", day: 14 }, firstWeekday: 1,
      expected: { window_start: "2026-02-14", window_end: "2026-02-14", precision: "day" } },
    { name: "month late leap year", selection: { kind: "month", year: 2028, month: 2, portion: "late" }, firstWeekday: 1,
      expected: { window_start: "2028-02-21", window_end: "2028-02-29", precision: "monthPortion" } },
  ];
  for (const { name, selection, firstWeekday, expected } of cases) {
    assert.deepEqual(resolve(selection, { firstWeekday }), expected, name);
  }
});

test("sunday-first week crossing a month boundary starts on the sunday", () => {
  const resolved = resolve({ kind: "thisWeek" }, {
    today: "2026-11-01",
    firstWeekday: 1,
    now: new Date("2026-11-01T12:00:00.000Z"),
  });
  assert.deepEqual(resolved, { window_start: "2026-11-01", window_end: "2026-11-07", precision: "week" });
});

test("invalid today is rejected", () => {
  assert.throws(() => resolve({ kind: "today" }, { today: "2026-13-01" }), { message: "invalid_today" });
  assert.throws(() => resolve({ kind: "today" }, { today: "2026-11-10" }), { message: "invalid_today" });
  assert.throws(() => resolve({ kind: "today" }, { today: "2026-11-04" }), { message: "invalid_today" });
});

test("invalid first weekday is rejected", () => {
  assert.throws(() => resolve({ kind: "thisWeek" }, { firstWeekday: 0 }), { message: "invalid_first_weekday" });
  assert.throws(() => resolve({ kind: "thisWeek" }, { firstWeekday: 8 }), { message: "invalid_first_weekday" });
  assert.throws(() => resolve({ kind: "thisWeek" }, { firstWeekday: 2.5 }), { message: "invalid_first_weekday" });
  assert.throws(() => resolve({ kind: "thisWeek" }, { firstWeekday: "2" }), { message: "invalid_first_weekday" });
});

test("invalid selection is rejected", () => {
  assert.throws(() => resolve({ kind: "week" }), { message: "invalid_selection" });
  assert.throws(() => resolve({ kind: "month", year: 2026 }), { message: "invalid_selection" });
  assert.throws(() => resolve({ kind: "month", year: 2026, month: 2, portion: "date" }), { message: "invalid_selection" });
  assert.throws(
    () => resolve({ kind: "month", year: 2026, month: 2, portion: "date", day: 31 }),
    { message: "invalid_selection" },
  );
});


const SELECTED = { kind: "month", year: 2026, month: 3, portion: "early" };
const SELECTED_WINDOW = { window_start: "2026-03-01", window_end: "2026-03-10", precision: "monthPortion" };

function window(values) {
  return resolveCustomWindow({ today: TODAY, firstWeekday: 1, now: NOW, ...values });
}

test("a selection wins and an agreeing explicit window is accepted", () => {
  assert.deepEqual(
    window({
      selection: SELECTED,
      windowStart: SELECTED_WINDOW.window_start,
      windowEnd: SELECTED_WINDOW.window_end,
      precision: SELECTED_WINDOW.precision,
    }),
    { window_start: "2026-03-01", window_end: "2026-03-10", precision: "monthPortion" },
  );
});

test("an explicit window that disagrees with the selection is rejected", () => {
  assert.throws(
    () => window({ selection: SELECTED, windowStart: "2026-03-01", windowEnd: "2026-03-31", precision: "month" }),
    { message: "invalid_selection_window" },
  );
  assert.throws(
    () => window({ selection: SELECTED, windowStart: "2026-03-01", windowEnd: "2026-03-10", precision: "month" }),
    { message: "invalid_selection_window" },
  );
});

test("the legacy date-only shape keeps working and defaults precision to day", () => {
  assert.deepEqual(
    window({ windowStart: "2026-03-01", windowEnd: "2026-03-10" }),
    { window_start: "2026-03-01", window_end: "2026-03-10", precision: "day" },
  );
  assert.deepEqual(
    window({ windowStart: "2026-03-01", windowEnd: "2026-03-31", precision: "month" }),
    { window_start: "2026-03-01", window_end: "2026-03-31", precision: "month" },
  );
});

test("the legacy shape rejects a reversed window and an unknown precision", () => {
  assert.throws(() => window({ windowStart: "2026-03-10", windowEnd: "2026-03-01" }), { message: "invalid_pinned_window" });
  assert.throws(() => window({ windowStart: "2026-3-1", windowEnd: "2026-03-02" }), { message: "invalid_pinned_window" });
  assert.throws(
    () => window({ windowStart: "2026-03-01", windowEnd: "2026-03-10", precision: "monthPortion" }),
    { message: "invalid_precision" },
  );
});

test("the legacy shape honours the due time rule and accepts a week window", () => {
  assert.deepEqual(
    window({ windowStart: "2026-03-02", windowEnd: "2026-03-08", precision: "week" }),
    { window_start: "2026-03-02", window_end: "2026-03-08", precision: "week" },
  );
  assert.throws(
    () => window({ windowStart: "2026-03-02", windowEnd: "2026-03-08", precision: "week", hasDueAt: true }),
    { message: "due_at_requires_day_precision" },
  );
});

test("a due time is only allowed on a single-day window", () => {
  assert.throws(
    () => window({ selection: { kind: "thisWeek" }, hasDueAt: true }),
    { message: "due_at_requires_day_precision" },
  );
  assert.throws(
    () => window({ selection: SELECTED, hasDueAt: true }),
    { message: "due_at_requires_day_precision" },
  );
  assert.deepEqual(
    window({ selection: { kind: "today" }, hasDueAt: true }),
    { window_start: "2026-11-07", window_end: "2026-11-07", precision: "day" },
  );
});
