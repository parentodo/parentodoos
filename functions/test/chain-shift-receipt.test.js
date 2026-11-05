const test = require("node:test");
const assert = require("node:assert/strict");
const firestore = require("firebase-admin/firestore");
const originalGetFirestore = firestore.getFirestore;
let database;
Object.defineProperty(firestore, "getFirestore", { value: () => database, configurable: true });
const { commitChainShift } = require("../src/firestore-adapter");
const callable = require("../index").commitChainShift;
Object.defineProperty(firestore, "getFirestore", { value: originalGetFirestore, configurable: true });

function fixture() {
  const at = new Date("2026-07-01T00:00:00.000Z");
  const docs = new Map(Object.entries({
    "users/user": { family_id: "family", member_id: "parent" },
    "family/family": { active_parent_user_ids: ["user"], user_ids: ["user"] },
    "family/family/members/parent": { role: "parent", user_id: "user" },
    "family/family/todos/todo": { status: "pending", window_start: "2026-07-01", window_end: "2026-07-01", updated_at: at },
  }));
  const reads = [];
  const writes = [];
  const writeAttempts = [];
  function collection(path) {
    return {
      doc(id) { return ref(`${path}/${id}`); },
      where(field, operator, value) { return { path, field, operator, value, query: true }; },
    };
  }
  function ref(path) {
    return { path, id: path.split("/").pop(), collection(name) { return collection(`${path}/${name}`); } };
  }
  database = {
    collection,
    async runTransaction(callback) {
      let writing = false;
      const pending = [];
      const tx = {
        async get(reference) {
          assert.equal(writing, false, "Firestore requires reads before writes");
          reads.push(reference.path);
          if (reference.query) {
            return { docs: [...docs.entries()]
              .filter(([path, data]) => path.startsWith(`${reference.path}/`)
                && data[reference.field] === reference.value)
              .map(([path, data]) => ({ id: path.split("/").pop(), data: () => data })) };
          }
          return { id: reference.id, exists: docs.has(reference.path), data: () => docs.get(reference.path) };
        },
        create(reference, value) { writing = true; writeAttempts.push(reference.path); pending.push(["create", reference.path, value]); },
        update(reference, value) { writing = true; writeAttempts.push(reference.path); pending.push(["update", reference.path, value]); },
      };
      const result = await callback(tx);
      for (const [kind, path, value] of pending) {
        if (kind === "create") assert.equal(docs.has(path), false);
        docs.set(path, kind === "update" ? { ...docs.get(path), ...value } : value);
        writes.push([kind, path]);
      }
      return result;
    },
  };
  const request = {
    databaseId: "parentodo-dev", operationId: "operation", targetTodoId: "todo",
    chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" },
    expectedUpdatedAtByTodoId: { todo: at.toISOString() },
  };
  const run = (changes = {}, uid = "user") => {
    const r = { ...request, ...changes };
    return commitChainShift(r.databaseId, uid, r.targetTodoId, r.chainIntent,
      r.expectedUpdatedAtByTodoId, r.operationId, new Date("2026-07-02T10:00:00.000Z"));
  };
  return { docs, reads, writes, writeAttempts, run, request, at };
}

for (const state of ["done", "deleted"]) {
  test(`lost acknowledgement replays receipt after target ${state}`, async () => {
    const f = fixture();
    const first = await f.run();
    assert.equal(first.ok, true);
    assert.equal(first.replayed, false);
    if (state === "deleted") f.docs.delete("family/family/todos/todo");
    else f.docs.set("family/family/todos/todo", { ...f.docs.get("family/family/todos/todo"), status: state });
    const writeCount = f.writes.length;
    const replay = await f.run();
    assert.deepEqual(replay, { ...first, replayed: true });
    assert.equal(f.writes.length, writeCount);
  });
}

test("authorization is checked before receipt access", async () => {
  for (const change of [
    (d) => d.delete("users/user"),
    (d) => d.set("users/user", { family_id: "other", member_id: "parent" }),
    (d) => d.set("family/family", { deleted_at: new Date(), active_parent_user_ids: ["user"] }),
    (d) => d.set("family/family", { active_parent_user_ids: [] }),
    (d) => d.set("family/family", { active_parent_user_ids: ["user"], archived_parent_user_ids: ["user"] }),
    (d) => d.set("family/family/members/parent", { role: "parent", user_id: "user", archived_at: new Date() }),
    (d) => d.set("family/family/members/parent", { role: "parent", user_id: "user", deleted_at: new Date() }),
    (d) => d.set("family/family/members/parent", { role: "parent", user_id: "other" }),
  ]) {
    const f = fixture();
    await f.run();
    change(f.docs);
    f.reads.length = 0;
    const writeCount = f.writes.length;
    await assert.rejects(f.run());
    assert.equal(f.reads.some((path) => path.includes("/activities/")), false);
    assert.equal(f.writes.length, writeCount);
  }
});

test("a valid parent in another family cannot read the first family's receipt", async () => {
  const f = fixture();
  await f.run();
  f.docs.set("users/user", { family_id: "other", member_id: "parent" });
  f.docs.set("family/other", { active_parent_user_ids: ["user"] });
  f.docs.set("family/other/members/parent", { role: "parent", user_id: "user" });
  f.reads.length = 0;
  await assert.rejects(f.run(), { message: "todo_not_found" });
  assert.equal(f.reads.some((path) => path.startsWith("family/family/activities/")), false);
});

function addOtherParent(f) {
  f.docs.set("users/peer", { family_id: "family", member_id: "peer-parent" });
  f.docs.set("family/family/members/peer-parent", { role: "parent", user_id: "peer" });
  f.docs.get("family/family").active_parent_user_ids.push("peer");
}

function registerRelative(f, overrides = {}) {
  const intent = { kind: "relativeOffset", offset: { day: 1 } };
  f.request.chainIntent = intent;
  f.docs.set("family/family/operations/operation", {
    schema_version: 1, type: "scheduleShift", actor_uid: "user", actor_member_id: "parent",
    payload: {
      actor_member_id: "parent", target_todo_id: "todo", affected_todo_ids: ["todo"],
      offset: intent.offset, expected_updated_at_by_todo_id: { todo: f.at },
    },
    ...overrides,
  });
}

for (const scenario of [
  {
    name: "other active parent and nonexistent target",
    change(f) {
      addOtherParent(f);
      return [{ targetTodoId: "missing", expectedUpdatedAtByTodoId: { missing: f.at } }, "peer"];
    },
  },
  {
    name: "same parent and different target",
    change(f) {
      return [{ targetTodoId: "different", expectedUpdatedAtByTodoId: { different: f.at } }];
    },
  },
  {
    name: "new intent after original target is done",
    change(f) {
      f.docs.get("family/family/todos/todo").status = "done";
      return [{ chainIntent: { kind: "relativeOffset", offset: { day: 1 } } }];
    },
  },
  {
    name: "different revisions after original target is deleted",
    change(f) {
      f.docs.delete("family/family/todos/todo");
      return [{ expectedUpdatedAtByTodoId: { todo: "2026-06-30T00:00:00Z" } }];
    },
  },
  { name: "other database", change() { return [{ databaseId: "parentodo-prod" }]; } },
  {
    name: "same UID with a new active Member",
    change(f) {
      f.docs.get("users/user").member_id = "new-parent";
      f.docs.set("family/family/members/new-parent", { role: "parent", user_id: "user" });
      return [{}];
    },
  },
]) {
  test(`receipt rejects ${scenario.name} without writes or target reads`, async () => {
    const f = fixture();
    await f.run();
    const args = scenario.change(f);
    f.reads.length = 0;
    const count = f.writes.length;
    await assert.rejects(f.run(...args), { message: "idempotency_request_mismatch" });
    assert.equal(f.writes.length, count);
    assert.equal(f.reads.some((path) => path.includes("/todos")), false);
  });
}

for (const chainIntent of [
  { kind: "invalid" },
  { kind: "relativeOffset", offset: [] },
  { kind: "relativeOffset", offset: { day: "1" } },
  { kind: "relativeOffset", offset: { hour: 1 } },
  { kind: "relativeOffset", offset: { weekOfYear: 1, week_of_year: 2 } },
  { kind: "relativeOffset", offset: { weekOfMonth: 1, week_of_month: 2 } },
  { kind: "pinned", window_start: "2026-02-30", window_end: "2026-07-02" },
]) {
  test(`malformed intent is rejected before receipt lookup ${JSON.stringify(chainIntent)}`, async () => {
    const f = fixture();
    await f.run();
    f.docs.delete("family/family/todos/todo");
    f.reads.length = 0;
    const count = f.writes.length;
    await assert.rejects(f.run({ chainIntent }), { message: "invalid_chain_intent" });
    assert.equal(f.reads.some((path) => path.includes("/activities/")), false);
    assert.equal(f.writes.length, count);
  });
}

for (const expectedUpdatedAtByTodoId of [
  { todo: "not-a-timestamp" }, { todo: null }, { unrelated: "2026-07-01T00:00:00Z" },
]) {
  test(`invalid revision map cannot replay ${JSON.stringify(expectedUpdatedAtByTodoId)}`, async () => {
    const f = fixture();
    await f.run();
    const count = f.writes.length;
    await assert.rejects(f.run({ expectedUpdatedAtByTodoId }));
    assert.equal(f.writes.length, count);
  });
}

for (const binding of [undefined, null, {}, { version: 99, canonical_request: "{}" },
  { version: 1, canonical_request: 42 }]) {
  test(`legacy or malformed binding fails closed ${JSON.stringify(binding)}`, async () => {
    const f = fixture();
    const first = await f.run();
    const receipt = f.docs.get(`family/family/activities/${first.activityId}`);
    if (binding === undefined) delete receipt.request_binding;
    else receipt.request_binding = binding;
    f.docs.delete("family/family/todos/todo");
    const count = f.writes.length;
    await assert.rejects(f.run(), { message: "invalid_idempotency_receipt" });
    assert.equal(f.writes.length, count);
  });
}

test("receipt distinguishes pinned from effect-equivalent relative intent", async () => {
  const f = fixture();
  await f.run();
  await assert.rejects(f.run({ chainIntent: { kind: "relativeOffset", offset: { day: 1 } } }),
    { message: "idempotency_request_mismatch" });
});

test("fresh execution cannot use another registered actor's operation ID", async () => {
  const f = fixture();
  addOtherParent(f);
  registerRelative(f, { actor_uid: "peer", actor_member_id: "peer-parent" });
  f.docs.get("family/family/operations/operation").payload.actor_member_id = "peer-parent";
  await assert.rejects(f.run(), { message: "operation_request_mismatch" });
  assert.equal(f.writes.length, 0);
});

for (const field of ["target_todo_id", "affected_todo_ids", "offset", "expected_updated_at_by_todo_id", "actor_member_id"]) {
  test(`fresh execution rejects mismatched registered ${field}`, async () => {
    const f = fixture();
    registerRelative(f);
    const payload = f.docs.get("family/family/operations/operation").payload;
    payload[field] = {
      target_todo_id: "other", affected_todo_ids: ["todo", "other"], offset: { day: 2 },
      expected_updated_at_by_todo_id: { todo: new Date("2026-06-30") }, actor_member_id: "peer-parent",
    }[field];
    await assert.rejects(f.run(), { message: "operation_request_mismatch" });
    assert.equal(f.writes.length, 0);
  });
}

test("relative registration does not guess a pinned request binding", async () => {
  const f = fixture();
  const pinned = f.request.chainIntent;
  registerRelative(f);
  await assert.rejects(f.run({ chainIntent: pinned }), { message: "operation_request_mismatch" });
  assert.equal(f.writes.length, 0);
});

for (const registered of [false, true]) {
  test(`bound relative replay survives deletion with registered=${registered}`, async () => {
    const f = fixture();
    if (registered) registerRelative(f);
    else f.request.chainIntent = { kind: "relativeOffset", offset: { day: 1 } };
    const first = await f.run();
    assert.equal(first.updatedTodos[0].window_start, "2026-07-02");
    f.docs.delete("family/family/todos/todo");
    f.docs.delete("family/family/operations/operation");
    f.reads.length = 0;
    const count = f.writes.length;
    assert.deepEqual(await f.run(), { ...first, replayed: true });
    assert.equal(f.reads.some((path) => path.includes("/todos")), false);
    assert.equal(f.writes.length, count);
  });
}

test("iOS sparse registered offset matches its zero-filled callable offset", async () => {
  const f = fixture();
  registerRelative(f);
  f.request.chainIntent = { kind: "relativeOffset", offset: { day: 1, year: 0, month: 0, week_of_year: 0 } };
  const first = await f.run();
  assert.equal(first.ok, true);
  assert.equal(first.replayed, false);
  assert.deepEqual(await f.run({ chainIntent: { kind: "relativeOffset", offset: { day: 1 } } }),
    { ...first, replayed: true });
});

test("supported calendar aliases normalize to the same bound request", async () => {
  const f = fixture();
  f.request.chainIntent = { kind: "relativeOffset", offset: { weekOfYear: 1, weekOfMonth: 1 } };
  const first = await f.run();
  assert.deepEqual(await f.run({ chainIntent: {
    kind: "relativeOffset", offset: { week_of_month: 1, week_of_year: 1 },
  } }), { ...first, replayed: true });
});

for (const field of ["year", "month", "week_of_year", "week_of_month", "day"]) {
  test(`relative binding includes ${field}`, async () => {
    const f = fixture();
    f.request.chainIntent = { kind: "relativeOffset", offset: { day: 1 } };
    await f.run();
    const count = f.writes.length;
    await assert.rejects(f.run({ chainIntent: {
      kind: "relativeOffset", offset: { day: 1, [field]: 2 },
    } }), { message: "idempotency_request_mismatch" });
    assert.equal(f.writes.length, count);
  });
}

for (const field of ["window_start", "window_end"]) {
  test(`pinned binding includes ${field}`, async () => {
    const f = fixture();
    await f.run();
    const count = f.writes.length;
    await assert.rejects(f.run({ chainIntent: { ...f.request.chainIntent, [field]: "2026-07-03" } }),
      { message: "idempotency_request_mismatch" });
    assert.equal(f.writes.length, count);
  });
}

test("binding records the full server request and normalizes timestamp representations", async () => {
  const f = fixture();
  const first = await f.run();
  const receipt = f.docs.get(`family/family/activities/${first.activityId}`);
  assert.equal(receipt.request_binding.version, 1);
  assert.deepEqual(JSON.parse(receipt.request_binding.canonical_request), {
    database_id: "parentodo-dev", family_id: "family", operation_id: "operation",
    actor_uid: "user", actor_member_id: "parent", target_todo_id: "todo",
    chain_intent: f.request.chainIntent, expected_updated_at_by_todo_id: { todo: f.at.toISOString() },
  });
  const count = f.writes.length;
  for (const timestamp of [f.at, "2026-07-01T09:00:00+09:00", firestore.Timestamp.fromDate(f.at)]) {
    assert.deepEqual(await f.run({ expectedUpdatedAtByTodoId: { todo: timestamp } }), { ...first, replayed: true });
  }
  assert.equal(f.writes.length, count);
});

test("bound chain replay keeps exact root even when another affected Todo exists", async () => {
  const f = fixture();
  f.docs.get("family/family/todos/todo").subscription_id = "subscription";
  f.docs.set("family/family/todos/later", {
    ...f.docs.get("family/family/todos/todo"), window_start: "2026-07-03", window_end: "2026-07-03",
  });
  f.request.chainIntent = { kind: "relativeOffset", offset: { day: 1, month: 0 } };
  f.request.expectedUpdatedAtByTodoId = { todo: f.at, later: f.at };
  const first = await f.run();
  assert.deepEqual(first.updatedTodoIds, ["later", "todo"]);
  assert.deepEqual(first.updatedTodos.map((row) => row.window_start), ["2026-07-02", "2026-07-04"]);
  f.docs.delete("family/family/todos/todo");
  const count = f.writes.length;
  assert.deepEqual(await f.run({
    chainIntent: { kind: "relativeOffset", offset: { month: 0, day: 1 } },
    expectedUpdatedAtByTodoId: { later: f.at.toISOString(), todo: f.at.toISOString() },
  }), { ...first, replayed: true });
  await assert.rejects(f.run({ targetTodoId: "later" }), { message: "idempotency_request_mismatch" });
  await assert.rejects(f.run({ expectedUpdatedAtByTodoId: { todo: f.at } }), { message: "idempotency_request_mismatch" });
  assert.equal(f.writes.length, count);
});

test("actual callable rejects invalid intent with unrelated revisions and deleted target", async () => {
  const f = fixture();
  await f.run();
  f.docs.delete("family/family/todos/todo");
  const count = f.writes.length;
  await assert.rejects(callable.run({ auth: { uid: "user" }, data: {
    ...f.request, chainIntent: { kind: "invalid" }, expectedUpdatedAtByTodoId: { unrelated: f.at.toISOString() },
  } }), { code: "invalid-argument", message: "invalid_chain_intent" });
  assert.equal(f.writes.length, count);
});

test("actual callable exposes legacy rejection as failed-precondition", async () => {
  const f = fixture();
  const first = await f.run();
  delete f.docs.get(`family/family/activities/${first.activityId}`).request_binding;
  await assert.rejects(callable.run({ auth: { uid: "user" }, data: f.request }),
    { code: "failed-precondition", message: "invalid_idempotency_receipt" });
});

test("actual callable rejects replay mismatches despite a supplied client fingerprint", async () => {
  const f = fixture();
  const first = await f.run();
  const original = f.docs.get(`family/family/activities/${first.activityId}`).request_binding;
  const count = f.writes.length;
  await assert.rejects(callable.run({ auth: { uid: "user" }, data: {
    ...f.request, chainIntent: { kind: "relativeOffset", offset: { day: 1 } }, request_binding: original,
  } }), { code: "failed-precondition", message: "idempotency_request_mismatch" });
  assert.equal(f.writes.length, count);
});

test("actual callable replays its properly bound pinned request after deletion", async () => {
  const f = fixture();
  const first = await callable.run({ auth: { uid: "user" }, data: f.request });
  f.docs.delete("family/family/todos/todo");
  const count = f.writes.length;
  assert.deepEqual(await callable.run({ auth: { uid: "user" }, data: f.request }), { ...first, replayed: true });
  assert.equal(f.writes.length, count);
});

test("fresh stale revision still records conflict without Todo updates", async () => {
  const f = fixture();
  const result = await f.run({ expectedUpdatedAtByTodoId: { todo: "2026-06-30T00:00:00Z" } });
  assert.equal(result.ok, false);
  assert.equal(result.reason, "stale_updated_at");
  assert.equal(f.writes.length, 1);
  assert.equal(f.writes[0][0], "create");
  assert.deepEqual(f.docs.get("family/family/todos/todo").updated_at, f.at);
  await assert.rejects(f.run(), { message: "invalid_idempotency_receipt" });
  assert.equal(f.writes.length, 1);
});

test("oversized full success and conflict Activities reject before any transaction write", async () => {
  for (const stale of [false, true]) {
    const f = fixture();
    const todo = f.docs.get("family/family/todos/todo");
    f.docs.delete("family/family/todos/todo");
    f.request.targetTodoId = "todo-00";
    f.request.chainIntent = { kind: "relativeOffset", offset: { day: 1 } };
    f.request.expectedUpdatedAtByTodoId = {};
    for (let index = 0; index < 50; index += 1) {
      const id = `todo-${String(index).padStart(2, "0")}`;
      f.docs.set(`family/family/todos/${id}`, { ...todo, subscription_id: "subscription", memo: "한".repeat(stale ? 7500 : 3667) });
      f.request.expectedUpdatedAtByTodoId[id] = stale ? new Date(0) : f.at;
    }
    const before = structuredClone([...f.docs]);
    await assert.rejects(callable.run({ auth: { uid: "user" }, data: f.request }),
      { code: "failed-precondition", message: "activity_size_exceeded" });
    assert.deepEqual([...f.docs], before);
    assert.deepEqual(f.writeAttempts, []);
    assert.deepEqual(f.writes, []);
  }
});

test("full receipt metadata and canonical request are counted before writes", async () => {
  const f = fixture();
  f.docs.get("family/family/todos/todo").memo = "x".repeat(480000);
  f.docs.get("family/family/members/parent").name = "x".repeat(100000);
  const before = structuredClone([...f.docs]);
  await assert.rejects(f.run(), { message: "activity_size_exceeded" });
  assert.deepEqual([...f.docs], before);
  assert.deepEqual(f.writeAttempts, []);
});

test("unsupported snapshot values fail closed before writes", async () => {
  const f = fixture();
  f.docs.get("family/family/todos/todo").unsupported = new Map();
  await assert.rejects(f.run(), { message: "unsupported_activity_value" });
  assert.deepEqual(f.writeAttempts, []);
});

test("fresh operation still rejects missing and nonpending targets", async () => {
  for (const status of ["missing", "done"]) {
    const f = fixture();
    if (status === "missing") f.docs.delete("family/family/todos/todo");
    else f.docs.set("family/family/todos/todo", { status });
    await assert.rejects(f.run(), { message: status === "missing" ? "todo_not_found" : "target_not_pending" });
    assert.equal(f.writes.length, 0);
  }
});
