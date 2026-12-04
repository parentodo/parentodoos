const test = require("node:test");
const assert = require("node:assert/strict");
const {
  customTodoId,
  planCustomTodoResolution,
  buildCustomTodoReceipt,
  RECEIPT_TTL_MS,
} = require("../src/custom-todos");
const { digest } = require("../src/lifecycle-operations");

const NOW = new Date("2026-11-07T12:00:00.000Z");
const TODAY = "2026-11-07";

function plan(overrides = {}) {
  return planCustomTodoResolution({
    operationId: "operation-1",
    selection: { kind: "today" },
    today: TODAY,
    firstWeekday: 1,
    ...overrides,
  }, NOW);
}

test("custom todo ids use the canonical operation and subject digest", () => {
  for (const subjectMemberId of [null, "child-1", "child-2"]) {
    const id = customTodoId("operation-1", subjectMemberId);
    assert.equal(id, `custom-${digest({ operationId: "operation-1", subjectMemberId }).slice(0, 40)}`);
    assert.match(id, /^custom-[0-9a-f]{40}$/);
    assert.notEqual(customTodoId("operation-2", subjectMemberId), id);
  }
});

test("family payload resolves the window for the null subject", () => {
  const resolved = plan();
  assert.deepEqual(resolved.window, {
    window_start: "2026-11-07",
    window_end: "2026-11-07",
    precision: "day",
  });
  assert.deepEqual(resolved.subjects, [{ todoId: customTodoId("operation-1", null), subjectMemberId: null }]);
});

test("member payload requires the canonical todo id for every subject", () => {
  const child = customTodoId("operation-1", "child-1");
  const resolved = plan({
    subjects: [{ todo_id: child, subject_member_id: "child-1" }],
  });
  assert.deepEqual(resolved.subjects, [{ todoId: child, subjectMemberId: "child-1" }]);

  assert.throws(() => plan({
    subjects: [{ todo_id: "custom-0000000000000000000000000000000000000000", subject_member_id: "child-1" }],
  }), /invalid_custom_todo_id/);
  assert.throws(() => plan({
    subjects: [{ todo_id: child, subject_member_id: "" }],
  }), /invalid_subject_members/);
  assert.throws(() => plan({
    subjects: [
      { todo_id: child, subject_member_id: "child-1" },
      { todo_id: child, subject_member_id: "child-1" },
    ],
  }), /invalid_subject_members/);
});

test("selection is required for a custom Todo window", () => {
  assert.throws(() => plan({ selection: null }), /invalid_selection/);
  assert.throws(() => plan({ selection: undefined }), /invalid_selection/);
});

test("operation id, due_at and subject count are validated before any write", () => {
  assert.throws(() => plan({ operationId: "" }), /invalid_operation_id/);
  assert.throws(() => plan({ operationId: "operation 1" }), /invalid_operation_id/);
  assert.throws(() => plan({ dueAt: "not-a-date" }), /invalid_due_at/);
  assert.throws(() => plan({ subjects: [] }), /invalid_subject_members/);
  assert.throws(() => plan({ subjects: new Array(51).fill({ todo_id: "x", subject_member_id: "y" }) }),
    /invalid_subject_members/);
});

test("due_at requires day precision", () => {
  const resolved = plan({ dueAt: "2026-11-07T00:00:00.000Z" });
  assert.equal(resolved.dueAt.toISOString(), "2026-11-07T00:00:00.000Z");
  assert.throws(() => plan({
    selection: { kind: "thisWeek" },
    dueAt: "2026-11-07T00:00:00.000Z",
  }), /due_at_requires_day_precision/);
});

test("the receipt is a server-only echo of the resolved window with a 7 day expiry", () => {
  const resolved = plan({ selection: { kind: "tomorrow" } });
  const receipt = buildCustomTodoReceipt({
    actorMemberId: "parent-1",
    subjectMemberId: null,
    window: resolved.window,
    dueAt: resolved.dueAt,
    createdAt: NOW,
  });
  assert.deepEqual(Object.keys(receipt).sort(), [
    "actor_member_id", "created_at", "due_at", "expires_at", "precision",
    "subject_kind", "subject_member_id", "window_end", "window_start",
  ]);
  assert.equal(receipt.subject_kind, "family");
  assert.equal(receipt.subject_member_id, null);
  assert.equal(receipt.window_start, "2026-11-08");
  assert.equal(receipt.due_at, null);
  assert.equal(receipt.expires_at.getTime() - NOW.getTime(), RECEIPT_TTL_MS);

  const memberReceipt = buildCustomTodoReceipt({
    actorMemberId: "parent-1",
    subjectMemberId: "child-1",
    window: resolved.window,
    dueAt: new Date("2026-11-08T00:00:00.000Z"),
    createdAt: NOW,
  });
  assert.equal(memberReceipt.subject_kind, "member");
  assert.equal(memberReceipt.subject_member_id, "child-1");
});

// SR-073 (Q-08): a This/Next Week create that drains too late to re-resolve its selection
// keeps the picked week as a pinned window, and is refused once that week has ended.
// 2026-11-02 is a Monday, so these weeks are picked with firstWeekday 2 (Calendar: 1 = Sunday).
test("a late-drained week create keeps the picked week as a pinned window", () => {
  const resolved = plan({
    selection: null, today: TODAY, firstWeekday: 2,
    windowStart: "2026-11-02", windowEnd: "2026-11-08", precision: "week",
  });
  assert.deepEqual(resolved.window, { window_start: "2026-11-02", window_end: "2026-11-08", precision: "week" });
});

test("a pinned week that has already ended is refused", () => {
  assert.throws(() => plan({
    selection: null, today: TODAY, firstWeekday: 2,
    windowStart: "2026-10-26", windowEnd: "2026-11-01", precision: "week",
  }), /window_end_before_today/);
});

test("a pinned window must be one week with a current today", () => {
  const week = { selection: null, firstWeekday: 2, windowStart: "2026-11-02", windowEnd: "2026-11-08", precision: "week" };
  assert.throws(() => plan({ ...week, precision: "day" }), /invalid_pinned_window/);
  assert.throws(() => plan({ ...week, windowEnd: "2026-11-09" }), /invalid_pinned_window/);
  assert.throws(() => plan({ ...week, today: "2026-11-01" }), /invalid_today/);
  assert.throws(() => plan({ ...week, today: undefined }), /invalid_today/);
});

// SR-033: the server owns the window. A pinned week is only the week a This/Next Week chip
// can have picked, so it starts on the client's first weekday and no later than a week out.
test("a pinned week must start on the first weekday the client sent", () => {
  const week = { selection: null, windowStart: "2026-11-02", windowEnd: "2026-11-08", precision: "week" };
  assert.throws(() => plan({ ...week, firstWeekday: 1 }), /invalid_pinned_window/);
  assert.throws(() => plan({ ...week, firstWeekday: undefined }), /invalid_pinned_window/);
  assert.throws(() => plan({
    ...week, firstWeekday: 2, windowStart: "2026-11-03", windowEnd: "2026-11-09",
  }), /invalid_pinned_window/);
  const sundayWeek = plan({ ...week, firstWeekday: 1, windowStart: "2026-11-08", windowEnd: "2026-11-14" });
  assert.equal(sundayWeek.window.window_start, "2026-11-08");
});

test("a pinned week may start at most seven days after today", () => {
  const week = { selection: null, firstWeekday: 7, precision: "week" };
  const nextWeek = plan({ ...week, windowStart: "2026-11-14", windowEnd: "2026-11-20" });
  assert.equal(nextWeek.window.window_start, "2026-11-14");
  assert.throws(() => plan({ ...week, windowStart: "2026-11-21", windowEnd: "2026-11-27" }), /invalid_pinned_window/);
  assert.throws(() => plan({ ...week, windowStart: "2031-11-15", windowEnd: "2031-11-21" }), /invalid_pinned_window/);
});

// SR-074 (Q-01): a Custom Todo create refuses a window that ends before the client's today,
// whatever selection picked it. A window that ends today is allowed.
test("a selected window that ends before today is refused", () => {
  const month = (fields) => ({ kind: "month", ...fields });
  for (const selection of [
    month({ year: 2026, month: 10 }),
    month({ year: 2025, month: 11 }),
    month({ year: 2026, month: 10, portion: "late" }),
    month({ year: 2026, month: 11, portion: "date", day: 6 }),
  ]) {
    assert.throws(() => plan({ selection }), /window_end_before_today/, JSON.stringify(selection));
  }
  assert.equal(plan({ selection: month({ year: 2026, month: 11, portion: "date", day: 7 }) }).window.window_end, "2026-11-07");
  assert.equal(plan({ selection: month({ year: 2026, month: 11 }) }).window.window_end, "2026-11-30");
});

test("the past check uses the client's today, not the server date", () => {
  const day = (value) => ({ kind: "month", year: 2026, month: 11, portion: "date", day: value });
  assert.throws(() => plan({ selection: day(7), today: "2026-11-08" }), /window_end_before_today/);
  assert.equal(plan({ selection: day(6), today: "2026-11-06" }).window.window_end, "2026-11-06");
});
