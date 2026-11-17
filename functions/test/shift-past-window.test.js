const test = require("node:test");
const assert = require("node:assert/strict");

const { earliestCivilToday, planChainShiftCommit } = require("../src/lifecycle-shift");

// 2026-11-16 12:00 in Seoul. The earliest civil date anywhere on Earth (UTC-12) is 2026-11-15.
const now = new Date("2026-11-16T03:00:00.000Z");
const revision = "2026-11-10T00:00:00.000Z";

function todo(id, windowStart, windowEnd, sortOrder) {
  return {
    id, status: "pending", sort_order: sortOrder, updated_at: revision,
    window_start: windowStart, window_end: windowEnd,
  };
}

function plan({ beforeTodos, chainIntent, mode = "chain" }) {
  return planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    today: earliestCivilToday(now),
    targetTodoId: beforeTodos[0].id,
    chainIntent,
    mode,
    beforeTodos,
    expectedUpdatedAtByTodoId: Object.fromEntries(beforeTodos.map((row) => [row.id, revision])),
  });
}

test("a move whose window ends before today is refused", () => {
  assert.throws(() => plan({
    beforeTodos: [todo("week", "2026-11-15", "2026-11-21", 1)],
    chainIntent: { kind: "relativeOffset", offset: { day: -7 } },
    mode: "soloRelative",
  }), /window_end_before_today/);
});

test("a pinned window that ends before today is refused", () => {
  assert.throws(() => plan({
    beforeTodos: [todo("week", "2026-11-15", "2026-11-21", 1)],
    chainIntent: { kind: "pinned", window_start: "2026-11-01", window_end: "2026-11-07" },
    mode: "soloPinned",
  }), /window_end_before_today/);
});

test("a chain move is refused when a successor would end before today", () => {
  assert.throws(() => plan({
    beforeTodos: [
      todo("target", "2026-11-15", "2026-11-21", 1),
      todo("successor", "2026-11-16", "2026-11-16", 2),
    ],
    chainIntent: { kind: "relativeOffset", offset: { day: -2 } },
  }), /window_end_before_today/);
});

test("a move whose window ends today is allowed", () => {
  const result = plan({
    beforeTodos: [todo("week", "2026-11-15", "2026-11-21", 1)],
    chainIntent: { kind: "relativeOffset", offset: { day: -5 } },
    mode: "soloRelative",
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_end, "2026-11-16");
});

test("a move ending on the earliest civil date still current somewhere is allowed", () => {
  // In UTC-10 it is still 2026-11-15, so a window ending that day is not in the past there.
  const result = plan({
    beforeTodos: [todo("week", "2026-11-15", "2026-11-21", 1)],
    chainIntent: { kind: "relativeOffset", offset: { day: -6 } },
    mode: "soloRelative",
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_end, "2026-11-15");
});
