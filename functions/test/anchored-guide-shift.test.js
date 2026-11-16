const test = require("node:test");
const assert = require("node:assert/strict");
const fixture = require("./fixtures/anchored-guide-shift.json");
const { planChainShiftCommit } = require("../src/lifecycle-shift");

const UPDATED_AT = "2027-01-01T00:00:00.000Z";

for (const mode of ["chain", "soloRelative"]) {
  for (const vector of fixture.vectors) {
    test(`${mode} shift of an anchored Guide Todo: ${vector.name}`, () => {
      const result = planChainShiftCommit({
        actorMemberId: "parent-1",
        now: new Date("2027-01-15T00:00:00.000Z"),
        targetTodoId: "t1",
        chainIntent: { kind: "relativeOffset", offset: vector.offset },
        mode,
        beforeTodos: [{
          id: "t1", status: "pending", sort_order: 1, updated_at: UPDATED_AT,
          guide_id: "g1", subscription_id: "g1__child-1", schedule_rule: vector.rule,
          window_start: vector.stored.start, window_end: vector.stored.end,
          ...(vector.stored.offset ? { shift_intent: { kind: "relativeOffset", offset: vector.stored.offset } } : {}),
        }],
        expectedUpdatedAtByTodoId: { t1: UPDATED_AT },
        anchorDates: vector.anchor ? { t1: vector.anchor } : {},
      });
      assert.equal(result.ok, true, JSON.stringify(result));
      const { fields } = result.todoUpdates[0];
      assert.deepEqual([fields.window_start, fields.window_end], [vector.expected.start, vector.expected.end]);
    });
  }
}
