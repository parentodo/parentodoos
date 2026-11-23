const test = require("node:test");
const assert = require("node:assert/strict");

const { earliestCivilToday, planChainShiftCommit } = require("../src/lifecycle-shift");
const { resolveCustomSelection } = require("../src/lifecycle-selection");

// Calendar oracle step 1: each test pins what the server computes TODAY for a golden whose decided value
// differs (docs/policies/domain/schedule-shift-rules.md SR-001, SR-008, SR-075). A pin goes red when the code
// changes in either direction; the fix commit (CS1 range, CS4 shape rule) rewrites it to the decided value.

const now = new Date("2026-11-23T03:00:00.000Z");
const today = earliestCivilToday(now);
const revision = "2026-11-10T00:00:00.000Z";

function customTodo(windowStart, windowEnd) {
  return {
    id: "custom", status: "pending", sort_order: 1, updated_at: revision, precision: "day",
    window_start: windowStart, window_end: windowEnd,
    shift_intent: { kind: "pinned", start: windowStart, end: windowEnd, precision: "day" },
  };
}

// The request the app sends for a Custom move: the day count from the old start to the new start, soloPinned
// (FamilyDataStoreScheduleShift.swift applyCustomShift, TodoLifecycleAPIRequestValidation.swift shiftIntent).
function wireIntent(days) {
  return { kind: "relativeOffset", offset: { day: days, month: 0, year: 0, week_of_year: 0 } };
}

function plan(todo, chainIntent, mode = "soloPinned") {
  return planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    today,
    targetTodoId: todo.id,
    chainIntent,
    mode,
    beforeTodos: [todo],
    expectedUpdatedAtByTodoId: { [todo.id]: revision },
  });
}

function written(todo, chainIntent) {
  const { window_start, window_end } = plan(todo, chainIntent).todoUpdates[0].fields;
  return [window_start, window_end];
}

test("the pins run against the client today 2026-11-22", () => {
  assert.equal(today, "2026-11-22");
});

test("G19 CR-075: Feb 1-28 stepper +1 month (wire {day: 28}) writes 03-01..03-28 today; decided 03-01..03-31", () => {
  assert.deepEqual(written(customTodo("2027-02-01", "2027-02-28"), wireIntent(28)), ["2027-03-01", "2027-03-28"]);
});

test("G20 CR-075: 2028 Mar 1-31 stepper -1 month (wire {day: -29}) writes 02-01..03-02 today; decided 02-01..02-29", () => {
  assert.deepEqual(written(customTodo("2028-03-01", "2028-03-31"), wireIntent(-29)), ["2028-02-01", "2028-03-02"]);
});

test("G21 CR-075: 2028 Feb 1-29 stepper +12 months (wire {day: 366}) writes 2029-02-01..03-01 today; decided 2029-02-01..02-28", () => {
  assert.deepEqual(written(customTodo("2028-02-01", "2028-02-29"), wireIntent(366)), ["2029-02-01", "2029-03-01"]);
});

test("G22a CR-075: Feb 1-28 date picker to May 1 (wire {day: 89}) writes 05-01..05-28 today; decided 05-01..05-31", () => {
  assert.deepEqual(written(customTodo("2027-02-01", "2027-02-28"), wireIntent(89)), ["2027-05-01", "2027-05-28"]);
});

test("G40 CR-RANGE: 2100-12-20..25 stepper +1 month (wire {day: 31}) writes 2101-01-20..25 today; decided date_out_of_range", () => {
  assert.deepEqual(written(customTodo("2100-12-20", "2100-12-25"), wireIntent(31)), ["2101-01-20", "2101-01-25"]);
});

test("G42 CR-RANGE: a direct {year: 8000} move is refused as window_end_before_today today; decided date_out_of_range", () => {
  // "10027-01-12" sorts before "2026-11-22" as a string, so the past check refuses a far-future window.
  assert.throws(
    () => plan(customTodo("2027-01-10", "2027-01-12"), { kind: "relativeOffset", offset: { year: 8000 } }),
    (error) => error.message === "window_end_before_today",
  );
});

test("G23 CR-001 CR-030: month selection 1900-02 all is refused as invalid_selection today; decided 1900-02-01..02-28", () => {
  assert.throws(
    () => resolveCustomSelection({ selection: { kind: "month", year: 1900, month: 2 }, today, firstWeekday: 1, now }),
    (error) => error.message === "invalid_selection",
  );
});
