"use strict";

// Defect pins of the M-SYNC design (design-msync-v2.md, section 10). Each test asserts what the code does TODAY and
// names the defect and the decided rule that will change it. The fix commit for that rule replaces the pin with the
// decided assertion; until then a failing pin means the behavior changed without that fix.

const test = require("node:test");
const assert = require("node:assert/strict");

const adapter = require("../src/firestore-adapter");
const adapterCore = require("../src/adapter-core");
const { selectShiftScope, planChainShiftCommit, sortChainCandidates } = require("../src/lifecycle-shift");

const R0 = "2031-01-01T00:00:00.000Z";
const R1 = "2031-01-02T00:00:00.000Z";
const NOW = new Date("2031-01-03T12:00:00.000Z");
const UID = "uid-1";
const FAMILY = "family-1";
const MEMBER = "member-1";

// One chain of one subscription and subject. t2 was moved before t1 by the other parent (revision r1), so the
// server order is t2, t1, t3; the device still shows t1, t2, t3 at r0.
function chainTodo(id, windowStart, windowEnd, updatedAt) {
  return {
    id,
    status: "pending",
    guide_id: "guide-1",
    subscription_id: "sub-1",
    subject_member_id: "child-1",
    window_start: windowStart,
    window_end: windowEnd,
    precision: "day",
    updated_at: updatedAt,
  };
}
const TODOS = [
  chainTodo("t1", "2031-01-10", "2031-01-10", R0),
  chainTodo("t2", "2031-01-05", "2031-01-05", R1),
  chainTodo("t3", "2031-01-20", "2031-01-20", R0),
];
const DEVICE_REVISIONS = { t1: R0, t2: R0, t3: R0 };
const PLUS_ONE_DAY = { kind: "relativeOffset", offset: { day: 1 } };

test("D1 full-scope request after a reorder moves a partial chain", async (t) => {
  // Pin for D1 (SY-06, owner decision Q-E). Today the legacy full-scope branch accepts the device's stale list:
  // only the server suffix t1, t3 moves, and t2's changed revision is never compared. Fails when legacyFullScope
  // is removed and the request is refused.
  await t.test("selectShiftScope and planChainShiftCommit accept it", () => {
    const candidates = sortChainCandidates(TODOS);
    assert.deepEqual(candidates.map((todo) => todo.id), ["t2", "t1", "t3"]);
    const scope = selectShiftScope({ candidates, targetTodoId: "t1", requestedIds: Object.keys(DEVICE_REVISIONS) });
    assert.equal(scope.ok, true);
    assert.deepEqual(scope.beforeTodos.map((todo) => todo.id), ["t1", "t3"]);
    const plan = planChainShiftCommit({
      beforeTodos: candidates,
      targetTodoId: "t1",
      chainIntent: PLUS_ONE_DAY,
      expectedUpdatedAtByTodoId: DEVICE_REVISIONS,
      now: NOW,
    });
    assert.equal(plan.ok, true);
    assert.deepEqual(plan.todoUpdates.map((update) => [update.id, update.fields.window_start]),
      [["t1", "2031-01-11"], ["t3", "2031-01-21"]]);
  });

  await t.test("commitChainShift commits t1 and t3 only", async () => {
    const docs = seedDocs(TODOS);
    const commitChainShift = loadCommitChainShift(memoryDb(docs));
    const result = await commitChainShift("parentodo-dev", UID, "t1", PLUS_ONE_DAY, DEVICE_REVISIONS, "op-d1", "chain", NOW);
    assert.equal(result.ok, true);
    assert.deepEqual(result.updatedTodoIds, ["t1", "t3"]);
    const startOf = (id) => docs.get(`family/${FAMILY}/todos/${id}`).window_start;
    assert.deepEqual([startOf("t1"), startOf("t2"), startOf("t3")], ["2031-01-11", "2031-01-05", "2031-01-21"]);
  });
});

// The commitChainShift callable with only the adapter call replaced, so a refusal reason goes through the
// callable's real HttpsError mapping (the pattern of commit-chain-shift-errors.test.js).
function callableThrowing(reason) {
  const original = adapter.commitChainShift;
  const modulePath = require.resolve("../src/index-todos");
  delete require.cache[modulePath];
  adapter.commitChainShift = async () => { throw new Error(reason); };
  try {
    return require("../src/index-todos").commitChainShift;
  } finally {
    adapter.commitChainShift = original;
    delete require.cache[modulePath];
  }
}

for (const reason of ["not_active_parent", "not_family_member", "actor_member_mismatch"]) {
  test(`D7 ${reason} reaches the device as permission-denied`, async () => {
    // D7 (SY-11, lead call LC-S5), the server half. commitChainShift's membership refusals map to permission-denied,
    // which the device classes as .permissionDenied, a terminal op code. The Rules then deny the inactive parent the
    // rejection write, so the device ends the op itself (LC5e, SyncDefectD7DrainTests) instead of retrying it
    // forever. Before the fix the reason was unmapped and left the callable as a retryable internal error.
    const request = {
      auth: { uid: UID },
      data: { operationId: "op-d7", targetTodoId: "t1", chainIntent: PLUS_ONE_DAY, expectedUpdatedAtByTodoId: { t1: R0 } },
    };
    await assert.rejects(callableThrowing(reason).run(request), (error) => {
      assert.equal(error.code, "permission-denied");
      assert.equal(error.message, reason);
      return true;
    });
  });
}

function seedDocs(todos) {
  const docs = new Map();
  docs.set(`users/${UID}`, { family_id: FAMILY, member_id: MEMBER });
  docs.set(`family/${FAMILY}`, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(`family/${FAMILY}/members/${MEMBER}`, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  for (const { id, ...fields } of todos) docs.set(`family/${FAMILY}/todos/${id}`, fields);
  return docs;
}

// The in-memory Firestore of formal-trace-replay.test.js (equality queries, transaction get/getAll/update; writes
// apply when the callback resolves). Plan step 6 (S6) replaces both copies with the shared replay harness.
function memoryDb(docs) {
  const snap = (docPath) => ({
    id: docPath.split("/").pop(),
    exists: docs.has(docPath),
    data: () => (docs.has(docPath) ? structuredClone(docs.get(docPath)) : undefined),
  });
  const collectionRef = (collPath) => ({
    path: collPath,
    doc: (id) => docRef(`${collPath}/${id}`),
    where: (field, op, value) => {
      assert.equal(op, "==", `memoryDb supports equality queries only, got ${op}`);
      return { query: true, collPath, field, value };
    },
  });
  const docRef = (docPath) => ({ path: docPath, id: docPath.split("/").pop(), collection: (name) => collectionRef(`${docPath}/${name}`) });
  const read = (ref) => {
    if (!ref.query) return snap(ref.path);
    const prefix = `${ref.collPath}/`;
    const matches = [...docs.keys()]
      .filter((key) => key.startsWith(prefix) && !key.slice(prefix.length).includes("/"))
      .filter((key) => docs.get(key)[ref.field] === ref.value)
      .sort();
    return { docs: matches.map(snap) };
  };
  return {
    collection: (name) => collectionRef(name),
    async runTransaction(callback) {
      const writes = [];
      const transaction = {
        get: async (ref) => read(ref),
        getAll: async (...refs) => refs.map(read),
        update: (ref, fields) => writes.push([ref.path, fields]),
      };
      const result = await callback(transaction);
      for (const [docPath, fields] of writes) docs.set(docPath, { ...docs.get(docPath), ...structuredClone(fields) });
      return result;
    },
  };
}

// The real chain-shift module with only adapter-core.dbFor replaced; chain-shift.js reads dbFor when it loads.
function loadCommitChainShift(db) {
  const original = adapterCore.dbFor;
  const modulePath = require.resolve("../src/chain-shift");
  delete require.cache[modulePath];
  adapterCore.dbFor = () => db;
  try {
    return require("../src/chain-shift").commitChainShift;
  } finally {
    adapterCore.dbFor = original;
    delete require.cache[modulePath];
  }
}

// D7 r1 (lead call: schedule integrity). The drain writes rejected to an op doc, the device cache still says queued
// (transaction writes reach it through the listener), and a second drain re-sends the shift. commitChainShift read the
// op doc only to compare its registration, and no receipt exists, so it applied the shift after the device had
// reported its failure. Pre-existing at base for every terminal shift outcome without a recorded result.
function registeredShift(state) {
  return {
    schema_version: 1, type: "scheduleShift", state, actor_uid: UID, actor_member_id: MEMBER,
    payload: { actor_member_id: MEMBER, target_todo_id: "t1", offset: { day: 1 }, mode: "chain",
      expected_updated_at_by_todo_id: { t1: R0 }, affected_todo_ids: ["t1"] },
  };
}
const SOLO = [chainTodo("t1", "2031-01-10", "2031-01-10", R0)];

test("D7 r1 commitChainShift refuses a shift whose op doc is already rejected, in the transaction that would write it", async () => {
  const docs = seedDocs(SOLO);
  docs.set("family/" + FAMILY + "/operations/op-t", registeredShift("rejected"));
  const commitChainShift = loadCommitChainShift(memoryDb(docs));
  await assert.rejects(
    commitChainShift("parentodo-dev", UID, "t1", PLUS_ONE_DAY, { t1: R0 }, "op-t", "chain", NOW),
    /operation_terminal/,
  );
  assert.equal(docs.get("family/" + FAMILY + "/todos/t1").window_start, "2031-01-10", "the Todo did not move");
});

test("D7 r1 an acknowledged op doc is not refused as terminal: a lost reply must not turn a success into a refusal", async () => {
  // No outcome is recorded for an applied shift (no receipts until QA), so the re-send is evaluated again; it must not
  // read as operation_terminal. Separate finding, pre-existing: that evaluation can call the device's own commit stale.
  const docs = seedDocs(SOLO);
  docs.set("family/" + FAMILY + "/operations/op-a", registeredShift("acknowledged"));
  const commitChainShift = loadCommitChainShift(memoryDb(docs));
  const result = await commitChainShift("parentodo-dev", UID, "t1", PLUS_ONE_DAY, { t1: R0 }, "op-a", "chain", NOW)
    .catch((error) => ({ ok: false, reason: error.message }));
  assert.notEqual(result.reason, "operation_terminal");
});
