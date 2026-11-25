"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const adapter = require("../src/firestore-adapter");
const { FAMILY, UID, memoryDb, commitChainShiftOn, seedDocs, dayToCivil } = require("./formal-replay-harness");

// 08:00 in Seoul on 2026-11-25 is 23:00 UTC on 2026-11-24, where the UTC date and the UTC-12 date are both 11-24.
const at0800Kst = new Date("2026-11-24T23:00:00Z");
const EPOCH = "2026-11-25";
const kstToday = dayToCivil(EPOCH, 0);
const kstYesterday = dayToCivil(EPOCH, -1);

// t1 and t2 are Guide Todos of one subscription; c1 is a Custom Todo. t1 and c1 end two days before the KST today.
const trace = {
  epoch: EPOCH,
  todos: [
    { id: "t1", kind: "guide", sortOrder: 0, status: "pending", window: { start: -2, end: -2 }, intent: null },
    { id: "t2", kind: "guide", sortOrder: 1, status: "pending", window: { start: 5, end: 5 }, intent: null },
    { id: "c1", kind: "custom", sortOrder: 0, status: "pending", window: { start: -2, end: -2 }, intent: null },
  ],
};

const dayOne = { kind: "relativeOffset", offset: { day: 1 } };
const toYesterday = { kind: "pinned", window_start: kstYesterday, window_end: kstYesterday };

async function shift({ target = "t1", ids = target === "t1" ? ["t1", "t2"] : [target], intent = dayOne, mode = "chain",
  today, now = at0800Kst, docs = seedDocs(trace) } = {}) {
  const commitChainShift = commitChainShiftOn(memoryDb(docs));
  const revisions = Object.fromEntries(ids.map((id) => [id, docs.get(`family/${FAMILY}/todos/${id}`)?.updated_at ?? "2030-12-01T00:00:00.000Z"]));
  try {
    const result = await commitChainShift("parentodo-dev", UID, target, intent, revisions, "op-q03", mode, now, today);
    return result.ok ? "accepted" : result.reason;
  } catch (error) {
    return error.message;
  }
}

const MOVES_ENDING_KST_YESTERDAY = {
  "a chain shift": {},
  "a solo relative shift": { ids: ["t1"], mode: "soloRelative" },
  "a solo pinned shift": { ids: ["t1"], mode: "soloPinned", intent: toYesterday },
  "a Custom Todo shift": { target: "c1" },
};

for (const [name, request] of Object.entries(MOVES_ENDING_KST_YESTERDAY)) {
  test(`Q-03: ${name} that ends yesterday in the client's civil today (KST morning, a day ahead of UTC) is refused`, async () => {
    assert.equal(await shift({ ...request, today: kstToday }), "window_end_before_today");
    assert.equal(await shift({ ...request, today: kstYesterday }), "accepted", "the same move is current on the UTC date");
  });
}

test("Q-03: a present civil today that is malformed or more than a day from the server UTC date is refused before any Todo is read", async () => {
  for (const today of ["2026-11-27", "2026-11-22", "2026-11-25T08:00", "2026-11-31", "", null, 20261125]) {
    assert.equal(await shift({ today }), "invalid_client_today", String(today));
    assert.equal(await shift({ today, target: "missing", ids: ["missing"] }), "invalid_client_today", `${today}: before the Todo read`);
  }
});

test("Q-03 transition (SR-006, same rule as SR-029): a shift with no civil today checks with the earliest civil today (UTC-12)", async () => {
  assert.equal(await shift({}), "accepted", "UTC-12 at 23:00 UTC is 11-24, the day the move ends");
  const at0900Utc = new Date("2026-11-25T09:00:00Z");
  assert.equal(await shift({ now: at0900Utc }), "accepted", "UTC-12 is still 11-24 when the UTC date is 11-25");
  assert.equal(await shift({ now: at0900Utc, today: "2026-11-25" }), "window_end_before_today");
});

test("Q-03: the civil today is not part of the durable registration compare (it is the send-time day, SR-102)", async () => {
  const docs = seedDocs(trace);
  const revisions = { t1: docs.get(`family/${FAMILY}/todos/t1`).updated_at, t2: docs.get(`family/${FAMILY}/todos/t2`).updated_at };
  docs.set(`family/${FAMILY}/operations/op-q03`, {
    schema_version: 1, type: "scheduleShift", actor_uid: UID, actor_member_id: "parent-1",
    payload: { actor_member_id: "parent-1", target_todo_id: "t1", offset: { day: 2 }, mode: "chain",
      expected_updated_at_by_todo_id: revisions, affected_todo_ids: ["t1", "t2"] },
  });
  assert.equal(await shift({ docs, intent: { kind: "relativeOffset", offset: { day: 2 } }, today: kstToday }), "accepted");
});

function callableWith(replacement) {
  const original = adapter.commitChainShift;
  const modulePath = require.resolve("../src/index-todos");
  delete require.cache[modulePath];
  adapter.commitChainShift = replacement;
  try {
    return require("../src/index-todos").commitChainShift;
  } finally {
    adapter.commitChainShift = original;
    delete require.cache[modulePath];
  }
}

const callableRequest = (data) => ({
  auth: { uid: "uid-1" },
  data: { operationId: "op-1", targetTodoId: "t1", chainIntent: dayOne, expectedUpdatedAtByTodoId: { t1: "x" }, ...data },
});

test("Q-03: the commitChainShift callable passes the request's civil today to the server shift", async () => {
  const seen = [];
  const callable = callableWith(async (...args) => {
    seen.push(args[8]);
    return { ok: true };
  });
  await callable.run(callableRequest({ today: "2026-11-25" }));
  await callable.run(callableRequest({}));
  assert.deepEqual(seen, ["2026-11-25", undefined]);
});

test("Q-03: the commitChainShift callable reports invalid_client_today as invalid-argument", async () => {
  const callable = callableWith(async () => { throw new Error("invalid_client_today"); });
  await assert.rejects(callable.run(callableRequest({ today: "2000-01-01" })), (error) => {
    assert.equal(error.code, "invalid-argument");
    assert.equal(error.message, "invalid_client_today");
    return true;
  });
});
