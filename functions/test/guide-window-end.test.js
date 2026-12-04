const test = require("node:test");
const assert = require("node:assert/strict");
const { classifyGuideWindowEnd, normalizeCreatedGuideTodo } = require("../src/guide-window-end");
const { resolveWindow } = require("../src/lifecycle-dates");

const weekRule = { calendar: "gregorian", distance: {}, window_duration: { day: 7 } };
const guideTodo = (fields) => ({ guide_id: "g", schedule_rule: weekRule, shift_intent: { kind: "none" }, ...fields });

const CREATED_AT = "2027-01-01T00:00:00.000000Z";
const LATER = "2027-01-02T00:00:00.000000Z";
const LATER_READ = new Date("2027-01-02T00:00:05.000Z");
const FAILED_PRECONDITION = 9;

function fakeSnapshot(created, { current = created, currentUpdateTime = CREATED_AT, currentReadTime = LATER_READ, updateError = null } = {}) {
  const writes = [];
  const preconditions = [];
  const ref = {
    update: async (fields, precondition) => {
      preconditions.push(precondition);
      if (updateError) throw updateError;
      if (precondition?.lastUpdateTime !== currentUpdateTime) {
        throw Object.assign(new Error("FAILED_PRECONDITION"), { code: FAILED_PRECONDITION });
      }
      writes.push(fields);
    },
    get: async () => ({
      exists: current != null, data: () => current, updateTime: currentUpdateTime, readTime: { toDate: () => currentReadTime }, ref,
    }),
  };
  return { writes, preconditions, updateTime: CREATED_AT, data: () => created, ref };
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

test("a pinned Guide window is reported and never rewritten, whatever its end", () => {
  const intent = { kind: "pinned", start: "2027-03-01", end: "2027-04-01", precision: "month" };
  const result = classifyGuideWindowEnd(guideTodo({
    schedule_rule: { distance: {}, window_duration: { month: 1 } },
    window_start: "2027-03-01", window_end: "2027-04-01", shift_intent: intent,
  }));
  assert.deepEqual(result, { kind: "pinned" });
});

const waitlistRule = { calendar: "gregorian", distance: { month: 2 }, target: null, window_duration: { month: 1 } };
const shiftedWaitlist = (offset, window_start, window_end) => guideTodo({
  schedule_rule: waitlistRule, window_start, window_end, shift_intent: { kind: "relativeOffset", offset },
});
const birth = (date) => new Date(`${date}T12:00:00.000Z`);

for (const { born, offset, start, inclusiveEnd, exclusiveEnd } of [
  { born: "2026-01-30", offset: { day: 1 }, start: "2026-03-31", inclusiveEnd: "2026-04-30", exclusiveEnd: "2026-05-01" },
  { born: "2026-01-29", offset: { day: 7 }, start: "2026-04-05", inclusiveEnd: "2026-05-05", exclusiveEnd: "2026-05-06" },
]) {
  test(`a day-shifted month window (born ${born}, ${JSON.stringify(offset)}) is judged against its anchor`, () => {
    assert.deepEqual(classifyGuideWindowEnd(shiftedWaitlist(offset, start, inclusiveEnd), birth(born)), { kind: "inclusive" });
    assert.deepEqual(
      classifyGuideWindowEnd(shiftedWaitlist(offset, start, exclusiveEnd), birth(born)),
      { kind: "exclusive", fields: { window_end: inclusiveEnd } },
    );
  });
}

test("a shifted window without an anchor, or whose start the anchor does not explain, is unmatched", () => {
  const todo = shiftedWaitlist({ day: 1 }, "2026-03-31", "2026-04-30");
  assert.deepEqual(classifyGuideWindowEnd(todo), { kind: "unmatched" });
  assert.deepEqual(classifyGuideWindowEnd(todo, birth("2026-01-29")), { kind: "unmatched" });
});

test("an offset whose components are all zero is checked by content, like an unshifted window", () => {
  const zero = { year: 0, month: 0, week_of_year: 0, day: 0 };
  const todo = guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08", shift_intent: { kind: "relativeOffset", offset: zero } });
  assert.deepEqual(classifyGuideWindowEnd(todo), { kind: "exclusive", fields: { window_end: "2027-03-07" } });
});

test("the create trigger leaves a shifted window alone because it has no anchor", async () => {
  const snapshot = fakeSnapshot(shiftedWaitlist({ day: 1 }, "2026-03-31", "2026-04-30"));
  assert.equal((await normalizeCreatedGuideTodo(snapshot)).kind, "unmatched");
  assert.deepEqual(snapshot.writes, []);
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

test("F15: a window the user moved after create is left alone by a late trigger", async () => {
  const created = guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" });
  const moved = { ...created, window_start: "2027-03-08", window_end: "2027-03-15", shift_intent: { kind: "relativeOffset", offset: { day: 7 } } };
  const snapshot = fakeSnapshot(created, { current: moved, currentUpdateTime: LATER });
  assert.deepEqual(await normalizeCreatedGuideTodo(snapshot), { kind: "changedSinceCreate" });
  assert.deepEqual(snapshot.writes, []);
});

test("F15: a window the user pinned in place after create is left alone by a late trigger", async () => {
  const created = guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" });
  const pinned = { ...created, shift_intent: { kind: "pinned", start: "2027-03-01", end: "2027-03-08", precision: "week" } };
  const snapshot = fakeSnapshot(created, { current: pinned, currentUpdateTime: LATER });
  assert.deepEqual(await normalizeCreatedGuideTodo(snapshot), { kind: "changedSinceCreate" });
  assert.deepEqual(snapshot.writes, []);
});

test("other write failures still reach the trigger", async () => {
  const unavailable = Object.assign(new Error("UNAVAILABLE"), { code: 14 });
  const snapshot = fakeSnapshot(guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }), { updateError: unavailable });
  await assert.rejects(normalizeCreatedGuideTodo(snapshot), unavailable);
});

test("F15: a Todo whose status changed after create still has its legacy end trimmed", async () => {
  const created = guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08", status: "pending" });
  const completed = { ...created, status: "done", completed_at: LATER };
  const now = new Date("2027-01-03T00:00:00.000Z");
  const snapshot = fakeSnapshot(created, { current: completed, currentUpdateTime: LATER });
  assert.deepEqual(await normalizeCreatedGuideTodo(snapshot, now), { kind: "exclusive", fields: { window_end: "2027-03-07" } });
  assert.deepEqual(snapshot.writes, [{ window_end: "2027-03-07", updated_at: LATER_READ, updated_by: "system" }]);
  assert.deepEqual(snapshot.preconditions, [{ lastUpdateTime: CREATED_AT }, { lastUpdateTime: LATER }]);
});
test("F15: a retried trim is dated at its re-read, so it is not dated before the write it retried over", async () => {
  const created = guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" });
  const completedAt = new Date("2027-01-02T00:00:00.000Z");
  const triggerStart = new Date("2027-01-01T00:00:00.000Z");
  const snapshot = fakeSnapshot(created, {
    current: { ...created, status: "done", completed_at: completedAt, updated_at: completedAt },
    currentUpdateTime: LATER,
  });
  await normalizeCreatedGuideTodo(snapshot, triggerStart);
  const [{ updated_at: trimmedAt }] = snapshot.writes;
  assert.ok(trimmedAt > completedAt, `trimmed at ${trimmedAt.toISOString()}, completed at ${completedAt.toISOString()}`);
  assert.deepEqual(trimmedAt, LATER_READ);
});
