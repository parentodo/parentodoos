const test = require("node:test");
const assert = require("node:assert/strict");

const { earliestCivilToday, planChainShiftCommit } = require("../src/lifecycle-shift");

const now = new Date("2031-01-06T12:00:00.000Z");
const revision = "2031-01-01T00:00:00.000Z";

function plan(todo, offset) {
  return planChainShiftCommit({
    beforeTodos: [todo],
    targetTodoId: todo.id,
    chainIntent: { kind: "relativeOffset", offset },
    expectedUpdatedAtByTodoId: { [todo.id]: revision },
    actorMemberId: "parent-1",
    mode: "soloRelative",
    now,
    today: earliestCivilToday(now),
  });
}

// Swift's ScheduleShiftService.shiftSolo returns no change for a zero offset; the server must not write
// relativeOffset(0) onto a Guide Todo that had no shift intent (lane RC B-7, SR-053).
test("a zero-day solo relative shift changes nothing", () => {
  const todo = {
    id: "t1", status: "pending", sort_order: 1, updated_at: revision, precision: "day",
    guide_id: "guide-1", subscription_id: "sub-1", shift_intent: null,
    window_start: "2031-01-13", window_end: "2031-01-19",
  };
  assert.deepEqual(plan(todo, { day: 0 }), { ok: true, todoUpdates: [] });
});

test("a one-day solo relative shift still writes its offset", () => {
  const todo = {
    id: "t1", status: "pending", sort_order: 1, updated_at: revision, precision: "day",
    guide_id: "guide-1", subscription_id: "sub-1", shift_intent: null,
    window_start: "2031-01-13", window_end: "2031-01-19",
  };
  const [update] = plan(todo, { day: 1 }).todoUpdates;
  assert.equal(update.fields.window_start, "2031-01-14");
  assert.equal(update.fields.shift_intent.offset.day, 1);
});
