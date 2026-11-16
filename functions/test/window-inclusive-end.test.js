const test = require("node:test");
const assert = require("node:assert/strict");
const { resolveWindow } = require("../src/lifecycle-dates");

const anchor = new Date("2027-03-01T00:00:00.000Z");

for (const [duration, end] of [
  [{ day: 7 }, "2027-03-07"],
  [{ day: 14 }, "2027-03-14"],
  [{ month: 1 }, "2027-03-31"],
]) {
  test(`Guide window ${JSON.stringify(duration)} ends on its last covered day`, () => {
    const window = resolveWindow(anchor, { calendar: "gregorian", distance: {}, window_duration: duration });
    assert.equal(window.window_start, "2027-03-01");
    assert.equal(window.window_end, end);
  });
}

test("a Guide window shifted by a delta keeps its inclusive length", () => {
  const window = resolveWindow(anchor, { calendar: "gregorian", distance: {}, window_duration: { day: 7 } }, 3);
  assert.equal(window.window_start, "2027-03-04");
  assert.equal(window.window_end, "2027-03-10");
});

test("a whole-month Guide window shifted by a month still covers the whole month", () => {
  const window = resolveWindow(
    new Date("2027-02-01T00:00:00.000Z"),
    { calendar: "gregorian", distance: {}, window_duration: { month: 1 } },
    { month: 1 },
  );
  assert.equal(window.window_start, "2027-03-01");
  assert.equal(window.window_end, "2027-03-31");
});

test("a month shift of a stored whole-month window keeps the month's last day", () => {
  const { planChainShiftCommit } = require("../src/lifecycle-shift");
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now: new Date("2027-01-15T00:00:00.000Z"),
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { month: 1 } },
    mode: "soloRelative",
    beforeTodos: [{
      id: "t1", status: "pending", sort_order: 1, precision: "month",
      updated_at: "2027-01-01T00:00:00.000Z",
      window_start: "2027-02-01", window_end: "2027-02-28",
    }],
    expectedUpdatedAtByTodoId: { t1: "2027-01-01T00:00:00.000Z" },
  });
  assert.equal(result.ok, true, JSON.stringify(result));
  const [update] = result.todoUpdates;
  assert.equal(update.fields.window_start, "2027-03-01");
  assert.equal(update.fields.window_end, "2027-03-31");
});

test("a whole-month window shifted back a month into February ends on February's last day", () => {
  const { shiftInclusiveEnd } = require("../src/lifecycle-dates");
  const shiftedStart = new Date("2027-02-01T12:00:00.000Z");
  const end = shiftInclusiveEnd(new Date("2027-03-31T12:00:00.000Z"), { month: -1 }, shiftedStart);
  assert.equal(end.toISOString().slice(0, 10), "2027-02-28");
  const clamped = shiftInclusiveEnd(new Date("2027-01-31T12:00:00.000Z"), { month: 1 }, new Date("2027-02-28T12:00:00.000Z"));
  assert.equal(clamped.toISOString().slice(0, 10), "2027-02-28");
});

function chainShiftPinnedSuccessor(pinned, offset) {
  const { planChainShiftCommit } = require("../src/lifecycle-shift");
  const updatedAt = "2027-01-01T00:00:00.000Z";
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now: new Date("2027-01-15T00:00:00.000Z"),
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset },
    mode: "chain",
    beforeTodos: [
      { id: "t1", status: "pending", sort_order: 1, updated_at: updatedAt, window_start: "2027-01-01", window_end: "2027-01-07" },
      {
        id: "t2", status: "pending", sort_order: 2, updated_at: updatedAt,
        window_start: pinned.start, window_end: pinned.end,
        shift_intent: { kind: "pinned", start: pinned.start, end: pinned.end, precision: "day" },
      },
    ],
    expectedUpdatedAtByTodoId: { t1: updatedAt, t2: updatedAt },
  });
  assert.equal(result.ok, true, JSON.stringify(result));
  return result.todoUpdates.find((update) => update.id === "t2").fields;
}

const pinnedChainShift = require("./fixtures/pinned-chain-shift.json");

for (const vector of pinnedChainShift.vectors) {
  test(`chain shift of a pinned Todo: ${vector.name}`, () => {
    const fields = chainShiftPinnedSuccessor(vector.pinned, vector.offset);
    assert.deepEqual(
      [fields.window_start, fields.window_end, fields.shift_intent.start, fields.shift_intent.end],
      [vector.expected.start, vector.expected.end, vector.expected.start, vector.expected.end],
    );
  });
}

for (const [mode, offset] of [["chain", { day: 1 }], ["soloPinned", { month: 1 }], ["soloRelative", { day: 1 }]]) {
  test(`a stored start-after-end window is rejected by a ${mode} shift, not repaired by the end clamp`, () => {
    const { planChainShiftCommit } = require("../src/lifecycle-shift");
    const updatedAt = "2027-01-01T00:00:00.000Z";
    assert.throws(() => planChainShiftCommit({
      now: new Date("2027-01-15T00:00:00.000Z"),
      targetTodoId: "t1",
      chainIntent: { kind: "relativeOffset", offset },
      mode,
      beforeTodos: [{
        id: "t1", guide_id: "g", status: "pending", sort_order: 1, updated_at: updatedAt,
        window_start: "2026-04-20", window_end: "2026-04-10",
      }],
      expectedUpdatedAtByTodoId: { t1: updatedAt },
    }), /invalid_existing_civil_date/);
  });
}
