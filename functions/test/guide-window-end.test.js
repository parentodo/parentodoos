const test = require("node:test");
const assert = require("node:assert/strict");
const { classifyGuideWindowEnd, normalizeCreatedGuideTodo } = require("../src/guide-window-end");
const { resolveWindow } = require("../src/lifecycle-dates");

const weekRule = { calendar: "gregorian", distance: {}, window_duration: { day: 7 } };
const guideTodo = (fields) => ({ guide_id: "g", schedule_rule: weekRule, shift_intent: { kind: "none" }, ...fields });

const CREATED_AT = "2027-01-01T00:00:00.000000Z";

function fakeSnapshot(data, updateError = null) {
  const writes = [];
  const preconditions = [];
  const ref = {
    update: async (fields, precondition) => {
      preconditions.push(precondition);
      if (updateError) throw updateError;
      writes.push(fields);
    },
  };
  return { writes, preconditions, updateTime: CREATED_AT, data: () => data, ref };
}

test("an old client's 8-day Guide week is classified exclusive and fixed to 7 days", () => {
  const result = classifyGuideWindowEnd(guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }));
  assert.deepEqual(result, { kind: "exclusive", fields: { window_end: "2027-03-07" } });
});

test("every window the fixed resolver writes is already inclusive", () => {
  for (const duration of [{ day: 5 }, { day: 7 }, { day: 14 }, { day: 21 }, { month: 1 }]) {
    for (const anchor of ["2027-01-31", "2027-02-28", "2027-03-15", "2028-02-29"]) {
      const window = resolveWindow(new Date(`${anchor}T12:00:00.000Z`), { distance: {}, window_duration: duration });
      const result = classifyGuideWindowEnd(guideTodo({ ...window, schedule_rule: { distance: {}, window_duration: duration } }));
      assert.equal(result.kind, "inclusive", `${anchor} ${JSON.stringify(duration)} ${JSON.stringify(window)}`);
    }
  }
});

test("a pinned Guide intent that mirrors the exclusive end moves with it", () => {
  const intent = { kind: "pinned", start: "2027-03-01", end: "2027-04-01", precision: "month" };
  const result = classifyGuideWindowEnd(guideTodo({
    schedule_rule: { distance: {}, window_duration: { month: 1 } },
    window_start: "2027-03-01", window_end: "2027-04-01", shift_intent: intent,
  }));
  assert.deepEqual(result.fields, { window_end: "2027-03-31", shift_intent: { ...intent, end: "2027-03-31" } });
});

test("custom Todos, month portions, single days and hand-pinned windows are left alone", () => {
  assert.equal(classifyGuideWindowEnd({ guide_id: null, window_start: "2027-03-01", window_end: "2027-03-08" }).kind, "notGuide");
  assert.equal(classifyGuideWindowEnd(guideTodo({ schedule_rule: { window_duration: "late" }, window_start: "2027-03-21", window_end: "2027-03-31" })).kind, "notComponent");
  assert.equal(classifyGuideWindowEnd(guideTodo({ schedule_rule: { distance: {} }, window_start: "2027-03-01", window_end: "2027-03-01" })).kind, "notComponent");
  assert.equal(classifyGuideWindowEnd(guideTodo({ schedule_rule: { window_duration: { day: 0 } }, window_start: "2027-03-01", window_end: "2027-03-01" })).kind, "emptyWindow");
  assert.equal(classifyGuideWindowEnd(guideTodo({ window_start: "2027-03-01", window_end: "2027-03-20" })).kind, "unmatched");
});

test("normalizing on create writes once, and a second pass is a no-op", async () => {
  const created = guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" });
  const now = new Date("2027-01-01T00:00:00.000Z");
  const first = fakeSnapshot(created);
  await normalizeCreatedGuideTodo(first, now);
  assert.deepEqual(first.writes, [{ window_end: "2027-03-07", updated_at: now, updated_by: "system" }]);
  const second = fakeSnapshot({ ...created, ...first.writes[0] });
  assert.equal((await normalizeCreatedGuideTodo(second, now)).kind, "inclusive");
  assert.deepEqual(second.writes, []);
});

test("normalizing on create only writes over the snapshot it read", async () => {
  const snapshot = fakeSnapshot(guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }));
  await normalizeCreatedGuideTodo(snapshot);
  assert.deepEqual(snapshot.preconditions, [{ lastUpdateTime: CREATED_AT }]);
});

test("a Todo changed after its create is left alone by a late trigger", async () => {
  const changed = Object.assign(new Error("FAILED_PRECONDITION"), { code: 9 });
  const snapshot = fakeSnapshot(guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }), changed);
  assert.deepEqual(await normalizeCreatedGuideTodo(snapshot), { kind: "changedSinceCreate" });
  assert.deepEqual(snapshot.writes, []);
});

test("other write failures still reach the trigger", async () => {
  const unavailable = Object.assign(new Error("UNAVAILABLE"), { code: 14 });
  const snapshot = fakeSnapshot(guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }), unavailable);
  await assert.rejects(normalizeCreatedGuideTodo(snapshot), unavailable);
});
