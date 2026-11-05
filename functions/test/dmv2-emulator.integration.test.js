const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const admin = require("firebase-admin");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");
const {
  purgeExpiredTerminalOperations,
  purgeExpiredAnchorRecalculations,
  recalculateMemberAnchors,
  discoverAnchorRecalculations,
  setAnchorRecalculationHooks,
  resumeAnchorRecalculation,
  applyCriticalGuideUpgrade,
  deterministicTodoId,
  upgradeGuide,
  unsubscribeGuide,
} = require("../src/firestore-adapter");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const AUTH_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || "127.0.0.1:9099";
const FIRESTORE_HOST = process.env.FIRESTORE_EMULATOR_HOST || "127.0.0.1:8080";
const FUNCTIONS_HOST = process.env.FUNCTIONS_EMULATOR_HOST || "127.0.0.1:5001";
const DATABASE_ID = process.env.FIRESTORE_DATABASE_ID || "parentodo-dev";
const requiredEmulatorHosts = [
  ["FIREBASE_AUTH_EMULATOR_HOST", process.env.FIREBASE_AUTH_EMULATOR_HOST],
  ["FIRESTORE_EMULATOR_HOST", process.env.FIRESTORE_EMULATOR_HOST],
  ["FUNCTIONS_EMULATOR_HOST", process.env.FUNCTIONS_EMULATOR_HOST],
].filter(([, value]) => !value).map(([name]) => name);
if (requiredEmulatorHosts.length > 0) {
  throw new Error(
    `Emulator integration prerequisites missing: set ${requiredEmulatorHosts.join(", ")}. ` +
    "Run the Auth, Firestore, and Functions emulators before invoking test:emulator.",
  );
}
const runId = crypto.randomUUID();
const cleanupApp = admin.initializeApp({ projectId: PROJECT_ID });
const app = admin.initializeApp({ projectId: PROJECT_ID }, `dmv2-${runId}`);
const db = getFirestore(app);
const auth = admin.auth(app);
const callableBase = `http://${FUNCTIONS_HOST}/${PROJECT_ID}/us-central1`;
const firestoreRestBase = `http://${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const id = (label) => `${label}-${runId}`;
const timestamp = () => Timestamp.fromDate(new Date());
const iso = (value) => (value?.toDate ? value.toDate().toISOString() : new Date(value).toISOString());

function encodeField(value) {
  if (value === null) return { nullValue: null };
  if (value instanceof Timestamp || value instanceof Date) return { timestampValue: iso(value) };
  if (typeof value === "string") return { stringValue: value };
  if (typeof value === "boolean") return { booleanValue: value };
  if (typeof value === "number") return Number.isInteger(value) ? { integerValue: String(value) } : { doubleValue: value };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(encodeField) } };
  return { mapValue: { fields: Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encodeField(item)])) } };
}
function encodeFields(value) {
  return { fields: Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encodeField(item)])) };
}

async function authenticatedUser(label) {
  const email = `${label}-${runId}@parentodo.test`;
  const created = await auth.createUser({ email, password: "test1234" });
  const response = await fetch(`http://${AUTH_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ email, password: "test1234", returnSecureToken: true }),
  });
  const signedIn = await response.json();
  assert.equal(response.ok, true, JSON.stringify(signedIn));
  return { ...created, ...signedIn };
}

async function fixture(label = "fixture") {
  const user = await authenticatedUser(label);
  const familyId = id(`${label}-family`);
  const familyRef = db.collection("family").doc(familyId);
  const createdAt = timestamp();
  const parentId = "parent";
  const childId = "child";
  const batch = db.batch();
  batch.set(db.collection("users").doc(user.uid), {
    uid: user.uid, family_id: familyId, member_id: parentId, created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef, {
    created_by: user.uid, user_ids: [user.uid], active_parent_user_ids: [user.uid],
    archived_parent_user_ids: [], deleted_at: null, created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef.collection("members").doc(parentId), {
    name: "Parent", role: "parent", gender: "unknown", user_id: user.uid,
    birth_date: Timestamp.fromDate(new Date("1985-01-01T00:00:00Z")), archived_at: null, deleted_at: null,
    created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef.collection("members").doc(childId), {
    name: "Child", role: "child", user_id: null, birth_date: Timestamp.fromDate(new Date("2018-01-01T00:00:00Z")),
    archived_at: null, deleted_at: null, created_at: createdAt, updated_at: createdAt,
  });
  const baselineGuideId = id(`${label}-guide`);
  const baselineSubscriptionId = `${baselineGuideId}__${parentId}`;
  batch.set(db.collection("guides").doc(baselineGuideId), {
    guide_id: baselineGuideId, version: 1, active_version: 1, hash: `hash-${baselineGuideId}`,
    update_policy: "normal", generation_complete: true, items: [], updated_at: createdAt,
  });
  batch.set(familyRef.collection("guideSubscriptions").doc(baselineSubscriptionId), {
    guide_id: baselineGuideId, subject_kind: "member", subject_member_id: parentId, guide_version: 1,
    guide_hash: `hash-${baselineGuideId}`, subscribed_at: createdAt, subscribed_by: parentId,
    anchor_ref: { member_id: parentId, owner_member_id: parentId, kind: "birth_date" },
    active: true, unsubscribed_at: null, revision: 1, updated_at: createdAt,
  });
  batch.set(familyRef.collection("todos").doc(`${baselineSubscriptionId}__seed`), {
    guide_id: baselineGuideId, subscription_id: baselineSubscriptionId, source_guide_item_id: "seed",
    subject_member_id: parentId, status: "pending", title: "Seed Todo", window_start: "2026-07-01",
    window_end: "2026-07-01", shift_intent: { kind: "none" }, created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef.collection("activities").doc(`fixture-${runId}`), {
    family_id: familyId, action: ".fixtureSeed", created_by: parentId, target_todo_ids: [],
    before_snapshot: [], after_snapshot: [], previous_status: null, created_at: createdAt,
  });
  await batch.commit();
  return { user, familyId, familyRef, parentId, childId };
}

async function seedTodo(familyRef, todoId, overrides = {}) {
  const value = {
    title: todoId, status: "pending", subject_member_id: "parent", member_id: "parent", subscription_id: null,
    window_start: "2026-07-01", window_end: "2026-07-01", precision: "day", schedule_rule: null,
    shift_intent: { kind: "pinned", window_start: "2026-07-01", window_end: "2026-07-01" },
    created_at: timestamp(), updated_at: timestamp(), ...overrides,
  };
  await familyRef.collection("todos").doc(todoId).set(value);
  return value;
}


async function callable(name, token, data) {
  const response = await fetch(`${callableBase}/${name}`, {
    method: "POST", headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ data: { databaseId: DATABASE_ID, ...data } }),
  });
  const body = await response.json();
  if (body.data == null && body.result != null) body.data = body.result;
  return { response, body };
}

async function expectError(name, token, data, code) {
  const result = await callable(name, token, data);
  assert.equal(result.body.error?.status, code, `${name}: ${JSON.stringify(result.body)}`);
  return result;
}

async function read(ref) {
  const snapshot = await ref.get();
  return snapshot.exists ? snapshot.data() : null;
}
async function activities(familyRef, todoId) {
  const snapshot = await familyRef.collection("activities").where("target_todo_ids", "array-contains", todoId).get();
  return snapshot.docs.map((doc) => ({ id: doc.id, ...doc.data() }));
}
async function clientPatch(path, token, value) {
  return fetch(`${firestoreRestBase}/${path}`, {
    method: "PATCH", headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify(encodeFields(value)),
  });
}
async function waitFor(predicate, timeoutMs = 5000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await predicate()) return;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  assert.fail("Timed out waiting for emulator trigger state");
}

test.after(async () => { await Promise.all([app.delete(), cleanupApp.delete()]); });

test("auth, scope, schema, stale revision rejection leaves seeded Todo unchanged", async () => {
  const { user, familyRef } = await fixture("reject");
  const todoId = id("reject-todo");
  const seeded = await seedTodo(familyRef, todoId, { subscription_id: id("sub") });
  const ref = familyRef.collection("todos").doc(todoId);
  const before = await read(ref);
  await expectError("commitChainShift", null, {}, "UNAUTHENTICATED");
  await expectError("commitChainShift", user.idToken, { targetTodoId: todoId, chainIntent: {}, expectedUpdatedAtByTodoId: {} }, "INVALID_ARGUMENT");
  await expectError("commitChainShift", user.idToken, { operationId: id("outside-op"), targetTodoId: id("outside"), chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" }, expectedUpdatedAtByTodoId: { [id("outside")]: iso(seeded.updated_at) } }, "FAILED_PRECONDITION");
  await expectError("commitChainShift", user.idToken, { operationId: id("stale-op"), targetTodoId: todoId, chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" }, expectedUpdatedAtByTodoId: { [todoId]: new Date(0).toISOString() } }, "FAILED_PRECONDITION");
  assert.deepEqual(await read(ref), before);
  assert.equal(seeded.status, "pending");
});

test("full chain Activity below the byte bound commits intact and oversized requests write nothing", async () => {
  const { activitySizeUpperBound, MAX_ACTIVITY_BYTES } = require("../src/activity-size");
  for (const oversized of [false, true]) {
    const { user, familyRef, parentId } = await fixture(`size-${oversized}`);
    const memo = oversized ? "한".repeat(3667) : "한".repeat(2666) + "😀";
    const revisions = {};
    const todoIds = [];
    const batch = db.batch();
    const at = timestamp();
    for (let index = 0; index < 50; index += 1) {
      const todoId = `size-${String(index).padStart(2, "0")}-${runId}`;
      todoIds.push(todoId);
      revisions[todoId] = at.toDate().toISOString();
      batch.set(familyRef.collection("todos").doc(todoId), {
        title: `Todo ${index}`, status: "pending", memo, subscription_id: id("size-sub"),
        subject_member_id: parentId, window_start: "2026-07-01", window_end: "2026-07-01",
        precision: "day", schedule_rule: { distance: { day: 1 } },
        shift_intent: { kind: "relativeOffset", offset: { day: 0 } }, created_at: at, updated_at: at,
      });
    }
    const operationId = id(`size-operation-${oversized}`);
    const operationRef = familyRef.collection("operations").doc(operationId);
    batch.set(operationRef, {
      schema_version: 1, type: "scheduleShift", actor_uid: user.uid, actor_member_id: parentId, state: "queued",
      payload: { actor_member_id: parentId, target_todo_id: todoIds[0], affected_todo_ids: todoIds,
        offset: { day: 1 }, expected_updated_at_by_todo_id: Object.fromEntries(todoIds.map((todoId) => [todoId, at])) },
      created_at: at, updated_at: at,
    });
    await batch.commit();
    const request = { operationId, targetTodoId: todoIds[0], chainIntent: { kind: "relativeOffset", offset: { day: 1 } },
      expectedUpdatedAtByTodoId: revisions };
    async function state() {
      const result = {};
      for (const name of ["todos", "activities", "operations"]) {
        const snapshot = await familyRef.collection(name).get();
        result[name] = snapshot.docs.map((doc) => [doc.id, doc.data()]).sort(([a], [b]) => a.localeCompare(b));
      }
      return result;
    }
    const before = await state();
    if (oversized) {
      for (const attempt of [request, request, { ...request, operationId: id("size-unregistered") }]) {
        const rejected = await expectError("commitChainShift", user.idToken, attempt, "FAILED_PRECONDITION");
        assert.equal(rejected.body.error.message, "activity_size_exceeded");
        assert.deepEqual(await state(), before, "rejected request must preserve every Todo, Activity and operation");
      }
    } else {
      const result = await callable("commitChainShift", user.idToken, request);
      assert.equal(result.response.status, 200, JSON.stringify(result.body));
      assert.equal(result.body.data.updatedTodos.length, 50);
      const receiptRef = familyRef.collection("activities").doc(result.body.data.activityId);
      const receipt = await read(receiptRef);
      assert.equal(receipt.before_snapshot.length, 50);
      assert.equal(receipt.after_snapshot.length, 50);
      for (const row of [...receipt.before_snapshot, ...receipt.after_snapshot]) assert.equal(row.memo, memo);
      assert.equal(receipt.request_binding.version, 1);
      assert.ok(activitySizeUpperBound(receiptRef.path, receipt) < MAX_ACTIVITY_BYTES);
      assert.equal(JSON.parse(receipt.request_binding.canonical_request).expected_updated_at_by_todo_id[todoIds[0]], revisions[todoIds[0]]);
      for (const todoId of todoIds) {
        const todo = await read(familyRef.collection("todos").doc(todoId));
        assert.equal(todo.window_start, "2026-07-02");
        assert.equal(todo.memo, memo);
      }
      assert.deepEqual(await read(operationRef), before.operations[0][1]);
      const after = await state();
      const replay = await callable("commitChainShift", user.idToken, request);
      assert.equal(replay.body.data.replayed, true);
      assert.deepEqual(await state(), after);
      console.log(`intact fifty-Todo Activity conservative bytes=${activitySizeUpperBound(receiptRef.path, receipt)}`);
    }
  }
});

test("authenticated chain shift persists canonical dates and one deterministic Activity", async () => {
  const { user, familyRef } = await fixture("chain");
  const todoId = id("chain-todo");
  const seeded = await seedTodo(familyRef, todoId, { subscription_id: id("sub") });
  const result = await callable("commitChainShift", user.idToken, {
    operationId: id("chain-op"),
    targetTodoId: todoId, chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" },
    expectedUpdatedAtByTodoId: { [todoId]: iso(seeded.updated_at) },
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  const changed = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(changed.window_start, "2026-07-02");
  assert.equal(changed.window_end, "2026-07-02");
  assert.equal(changed.shift_intent.start, "2026-07-02");
  assert.equal(changed.shift_intent.end, "2026-07-02");
  const rows = await activities(familyRef, todoId);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].action, ".todoShifted");
  assert.deepEqual(rows[0].target_todo_ids, [todoId]);
  assert.equal(rows[0].request_binding.version, 1);
  const bound = JSON.parse(rows[0].request_binding.canonical_request);
  assert.equal(bound.actor_uid, user.uid);
  assert.equal(bound.target_todo_id, todoId);
  assert.deepEqual(bound.chain_intent, {
    kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02",
  });
  assert.equal((await familyRef.collection("operations").get()).empty, true);
  await familyRef.collection("todos").doc(todoId).delete();
  const replay = await callable("commitChainShift", user.idToken, {
    operationId: id("chain-op"), targetTodoId: todoId, chainIntent: bound.chain_intent,
    expectedUpdatedAtByTodoId: { [todoId]: iso(seeded.updated_at) },
  });
  assert.equal(replay.response.ok, true, JSON.stringify(replay.body));
  assert.deepEqual(replay.body.data, { ...result.body.data, replayed: true });
  assert.equal((await familyRef.collection("todos").doc(todoId).get()).exists, false);
  assert.equal((await activities(familyRef, todoId)).length, 1);
});

test("E1b direct client schedule writes are denied and authoritative Todo is unchanged", async () => {
  const { user, familyId, familyRef } = await fixture("direct-deny");
  const todoId = id("direct-todo");
  const seeded = await seedTodo(familyRef, todoId);
  const baseline = await read(familyRef.collection("todos").doc(todoId));
  for (const mutation of [
    { window_start: "2026-07-02", window_end: "2026-07-02" },
    { windowStart: "2026-07-02" },
    { schedule_rule: { calendar: "gregorian", month: 2, day: 2 } },
    { shift_intent: { kind: "relativeOffset", offset: { day: 1 } } },
  ]) {
    const response = await clientPatch(`family/${familyId}/todos/${todoId}`, user.idToken, mutation);
    assert.equal(response.status, 403);
  }
  assert.deepEqual(await read(familyRef.collection("todos").doc(todoId)), baseline);
  assert.equal(seeded.status, "pending");
});

test("status transition, archive, restore, and hard-delete prove state and Activities", async () => {
  const { user, familyRef, parentId } = await fixture("lifecycle");
  const todoId = id("lifecycle-todo");
  let todo = await seedTodo(familyRef, todoId);
  let result = await callable("transitionTodoStatus", user.idToken, { operationId: id("status-op"), todoId, targetStatus: "done", expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  todo = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(todo.status, "done");
  assert.equal(typeof todo.completed_at?.toDate, "function");
  assert.equal(todo.completed_by, parentId);
  const completedAt = iso(todo.completed_at);
  const doneActivity = (await activities(familyRef, todoId)).find((row) => row.action === ".todoDone");
  assert.equal(doneActivity.created_by, parentId);
  assert.equal(doneActivity.actor_member_id, parentId);
  assert.equal(doneActivity.actor_name, "Parent");
  assert.equal(doneActivity.before_snapshot[0].id, todoId);
  assert.equal(doneActivity.before_snapshot[0].todo_id, todoId);
  assert.equal(doneActivity.after_snapshot[0].id, todoId);
  assert.equal(doneActivity.after_snapshot[0].todo_id, todoId);
  result = await callable("archiveTodo", user.idToken, { operationId: id("archive-op"), todoId, expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  todo = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(todo.status, "archived");
  assert.equal(iso(todo.archived_at), result.body.data.updatedAt);
  assert.deepEqual({
    status: todo.completion_provenance?.status,
    completed_at: iso(todo.completion_provenance?.completed_at),
    completed_by: todo.completion_provenance?.completed_by,
  }, { status: "done", completed_at: completedAt, completed_by: parentId });
  assert.equal(todo.archived_by, parentId);
  assert.equal(todo.updated_by, parentId);
  assert.ok(todo.pending_purge_at);
  result = await callable("restoreTodo", user.idToken, { operationId: id("restore-op"), todoId, expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  todo = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(todo.status, "done");
  assert.equal(todo.completed_at && iso(todo.completed_at), completedAt);
  assert.equal(todo.completed_by, parentId);
  assert.equal(todo.completion_provenance, null);
  const rows = await activities(familyRef, todoId);
  assert.deepEqual(rows.map((row) => row.action).sort(), [".todoArchived", ".todoDone", ".todoRestored"].sort());

  const expiringId = id("expired");
  todo = await seedTodo(familyRef, expiringId, { status: "archived", previous_status: "pending", pending_purge_at: new Date(Date.now() - 1000), updated_at: timestamp() });
  result = await callable("hardDeleteExpiredTodo", user.idToken, { operationId: id("delete-op"), todoId: expiringId, expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  assert.equal(await read(familyRef.collection("todos").doc(expiringId)), null);
});
test("status transition persists canonical occurred_on, clears it on revert, and validates optional input", async () => {
  const { user, familyRef, parentId } = await fixture("status-occurred-on");
  const todoId = id("occurred-on");
  let todo = await seedTodo(familyRef, todoId);
  const operationId = id("occurred-on-done");
  let result = await callable("transitionTodoStatus", user.idToken, {
    operationId, todoId, targetStatus: "done", expectedUpdatedAt: iso(todo.updated_at), occurred_on: "2026-07-04",
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  todo = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(todo.occurred_on, "2026-07-04");
  assert.equal(todo.completed_by, parentId);
  assert.equal(typeof todo.completed_at?.toDate, "function");
  const doneUpdatedAt = iso(todo.updated_at);
  const doneActivity = (await activities(familyRef, todoId)).find((row) => row.operation_id === operationId);
  assert.equal(doneActivity.after_snapshot[0].occurred_on, "2026-07-04");

  result = await callable("transitionTodoStatus", user.idToken, {
    operationId, todoId, targetStatus: "done", expectedUpdatedAt: doneUpdatedAt, occurred_on: "2026-07-04",
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  assert.equal(result.body.data.replayed, true);
  await expectError("transitionTodoStatus", user.idToken, {
    operationId,
    todoId,
    targetStatus: "done",
    expectedUpdatedAt: doneUpdatedAt,
    occurred_on: "2026-07-05",
  }, "INVALID_ARGUMENT");

  result = await callable("transitionTodoStatus", user.idToken, {
    operationId: id("occurred-on-revert"), todoId, targetStatus: "pending", expectedUpdatedAt: doneUpdatedAt,
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  todo = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(todo.completed_at, null);
  assert.equal(todo.completed_by, null);
  assert.equal(todo.occurred_on, null);

  const missingId = id("occurred-on-missing");
  let missing = await seedTodo(familyRef, missingId);
  result = await callable("transitionTodoStatus", user.idToken, {
    operationId: id("occurred-on-missing-op"), todoId: missingId, targetStatus: "done", expectedUpdatedAt: iso(missing.updated_at),
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  missing = await read(familyRef.collection("todos").doc(missingId));
  assert.equal(missing.occurred_on, null);

  const nullId = id("occurred-on-null");
  let nullTodo = await seedTodo(familyRef, nullId);
  result = await callable("transitionTodoStatus", user.idToken, {
    operationId: id("occurred-on-null-op"), todoId: nullId, targetStatus: "done", expectedUpdatedAt: iso(nullTodo.updated_at), occurred_on: null,
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  nullTodo = await read(familyRef.collection("todos").doc(nullId));
  assert.equal(nullTodo.occurred_on, null);

  const invalidId = id("occurred-on-invalid");
  const invalid = await seedTodo(familyRef, invalidId);
  await expectError("transitionTodoStatus", user.idToken, {
    operationId: id("occurred-on-invalid-op"), todoId: invalidId, targetStatus: "done",
    expectedUpdatedAt: iso(invalid.updated_at), occurred_on: "2026-02-30",
  }, "INVALID_ARGUMENT");
  assert.equal((await read(familyRef.collection("todos").doc(invalidId))).status, "pending");
});


test("anchor recalculation resumes 501 targets and emits one terminal summary", async () => {
  const { familyId, familyRef, childId } = await fixture("anchor-recalc");
  const memberRef = familyRef.collection("members").doc(childId);
  const beforeMember = (await memberRef.get()).data();
  const afterMember = {
    ...beforeMember,
    birth_date: Timestamp.fromDate(new Date("2019-01-01T00:00:00Z")),
    updated_at: timestamp(),
  };
  await memberRef.set(afterMember);

  const targetIds = Array.from({ length: 501 }, (_, index) => id(`anchor-target-${index}`));
  for (let offset = 0; offset < targetIds.length; offset += 400) {
    const batch = db.batch();
    for (const targetId of targetIds.slice(offset, offset + 400)) {
      batch.set(familyRef.collection("todos").doc(targetId), {
        title: targetId,
        status: "pending",
        subject_kind: "member",
        subject_member_id: childId,
        subscription_id: id("anchor-subscription"),
        guide_id: id("anchor-guide"),
        window_start: "2026-01-01",
        window_end: "2026-01-01",
        precision: "day",
        anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
        schedule_rule: { calendar: "gregorian", distance: { month: 1 } },
        shift_intent: { kind: "none" },
        created_at: timestamp(),
        updated_at: timestamp(),
      });
    }
    await batch.commit();
  }

  const eventId = id("anchor-event");
  const generationCrashes = new Set();
  let effectCrashPending = true;
  let finalizerCrashPending = true;
  setAnchorRecalculationHooks({
    generationPage: async ({ cursor, pageSize }) => {
      const boundary = cursor === null ? "first" : (pageSize === 0 ? "final" : "middle");
      if (!generationCrashes.has(boundary)) {
        generationCrashes.add(boundary);
        throw new Error(`injected_generation_${boundary}`);
      }
    },
    effectChunk: async () => {
      if (effectCrashPending) {
        effectCrashPending = false;
        throw new Error("injected_effect_chunk");
      }
    },
    finalizerCommit: async () => {
      if (finalizerCrashPending) {
        finalizerCrashPending = false;
        throw new Error("injected_finalizer");
      }
    },
  });
  let result = await recalculateMemberAnchors(
    DATABASE_ID,
    familyId,
    childId,
    beforeMember,
    afterMember,
    eventId
  );
  const initialOperation = await familyRef.collection("lifecycleOperations")
    .where("type", "==", "member-anchor-recalc-v2")
    .where("event_id", "==", eventId)
    .limit(1)
    .get();
  assert.equal(initialOperation.empty, false);
  assert.equal(initialOperation.docs[0].data().generation_cursor, null);
  assert.equal(initialOperation.docs[0].data().cursor, 0);
  assert.equal((await familyRef.collection("lifecycleMarkers")
    .where("operation_id", "==", initialOperation.docs[0].id).get()).size, 0);
  for (let attempt = 0; attempt < 40 && result.state !== "completed"; attempt += 1) {
    const operation = await familyRef.collection("lifecycleOperations")
      .where("type", "==", "member-anchor-recalc-v2")
      .where("event_id", "==", eventId)
      .limit(1)
      .get();
    assert.equal(operation.empty, false);
    try {
      if (attempt % 3 === 0) {
        const concurrent = await Promise.all([
          resumeAnchorRecalculation(DATABASE_ID, familyId, operation.docs[0].id),
          resumeAnchorRecalculation(DATABASE_ID, familyId, operation.docs[0].id),
        ]);
        result = concurrent.at(-1);
      } else {
        result = await resumeAnchorRecalculation(DATABASE_ID, familyId, operation.docs[0].id);
      }
    } catch (error) {
      assert.match(error.message, /^injected_generation_/);
    }
  }
  const recoveredOperation = (await familyRef.collection("lifecycleOperations")
    .doc(result.operationId).get()).data();
  assert.equal(recoveredOperation.generation_cursor, [...targetIds].sort().at(-1));
  assert.equal(recoveredOperation.cursor, 501);
  setAnchorRecalculationHooks();

  assert.equal(result.state, "completed");
  const markers = await familyRef.collection("lifecycleMarkers")
    .where("operation_id", "==", result.operationId)
    .get();
  assert.equal(markers.size, 501);
  const summaries = await familyRef.collection("activities")
    .where("operation_id", "==", result.operationId)
    .get();
  assert.equal(summaries.size, 1);
  assert.equal(summaries.docs[0].data().summary.target_count, 501);
  assert.equal(summaries.docs[0].data().summary.changed, 501);
  assert.deepEqual([...generationCrashes].sort(), ["final", "first", "middle"]);
  assert.equal(effectCrashPending, false);
  assert.equal(finalizerCrashPending, false);
});

test("anchor recalculation discovery fairly cycles stable due operations", async () => {
  const { familyRef } = await fixture("anchor-discovery");
  const cursorRef = db.collection("systemLifecycleCursors").doc("member-anchor-recalc-v2-running");
  await cursorRef.delete();

  const dueAt = Timestamp.fromDate(new Date("2025-01-01T00:00:00Z"));
  const operationIds = Array.from({ length: 20 }, (_, index) => id(`discovery-${String(index).padStart(2, "0")}`));
  const batch = db.batch();
  for (const operationId of operationIds) {
    batch.set(familyRef.collection("lifecycleOperations").doc(operationId), {
      type: "member-anchor-recalc-v2",
      state: "running",
      next_retry_at: dueAt,
    });
  }
  await batch.commit();

  const discovered = new Set();
  for (let pass = 0; pass < 4; pass += 1) {
    const rows = await discoverAnchorRecalculations(db, "running", new Date("2026-01-01T00:00:00Z"));
    rows.forEach((row) => discovered.add(row.id));
  }

  assert.deepEqual([...discovered].sort(), operationIds.sort());
  const cursor = (await cursorRef.get()).data();
  assert.equal(typeof cursor.document_path, "string");

  await cursorRef.delete();
  let oldestVisits = 0;
  const arrivalIds = [];
  for (let pass = 0; pass < 8; pass += 1) {
    const arrivalId = id(`z-arrival-${pass}`);
    arrivalIds.push(arrivalId);
    await familyRef.collection("lifecycleOperations").doc(arrivalId).set({
      type: "member-anchor-recalc-v2",
      state: "running",
      next_retry_at: dueAt,
    });
    const rows = await discoverAnchorRecalculations(db, "running", new Date("2026-01-01T00:00:00Z"));
    if (rows.some((row) => row.id === operationIds[0])) oldestVisits += 1;
  }
  assert.ok(oldestVisits >= 2, `oldest due operation was visited only ${oldestVisits} time(s)`);


  const cleanup = db.batch();
  for (const operationId of operationIds) {
    cleanup.delete(familyRef.collection("lifecycleOperations").doc(operationId));
  }
  for (const arrivalId of arrivalIds) {
    cleanup.delete(familyRef.collection("lifecycleOperations").doc(arrivalId));
  }
  cleanup.delete(cursorRef);
  await cleanup.commit();

  const loneId = id("discovery-lone");
  await familyRef.collection("lifecycleOperations").doc(loneId).set({
    type: "member-anchor-recalc-v2",
    state: "running",
    next_retry_at: dueAt,
  });
  const first = await discoverAnchorRecalculations(db, "running", new Date("2026-01-01T00:00:00Z"));
  const second = await discoverAnchorRecalculations(db, "running", new Date("2026-01-01T00:00:00Z"));
  assert.deepEqual(first.map((row) => row.id), [loneId]);
  assert.deepEqual(second.map((row) => row.id), [loneId]);
});

test("anchor discovery index failure is retryable and has zero effects", async () => {
  const { familyRef } = await fixture("anchor-index-failure");
  const operationRef = familyRef.collection("lifecycleOperations").doc(id("index-failure-op"));
  const dueAt = Timestamp.fromDate(new Date("2025-01-01T00:00:00Z"));
  await operationRef.set({
    type: "member-anchor-recalc-v2",
    state: "running",
    sealed: true,
    cursor: 0,
    targetCount: 1,
    next_retry_at: dueAt,
    updated_at: dueAt,
  });
  setAnchorRecalculationHooks({
    discovery: async () => {
      const error = new Error("injected missing index");
      error.code = "failed-precondition";
      throw error;
    },
  });
  await assert.rejects(
    resumeAnchorRecalculation(DATABASE_ID, null, null, new Date("2026-01-01T00:00:00Z")),
    (error) => error.code === "anchor_recalculation_discovery_failed"
      && error.retryable === true
      && error.discoveryFailures.length === 4
      && error.discoveryFailures.every((failure) => (
        failure.event === undefined
          && failure.code === "failed-precondition"
          && ["generatingTargets", "running", "retryable", "finalizing"].includes(failure.state)
      ))
  );
  setAnchorRecalculationHooks();
  assert.equal((await familyRef.collection("lifecycleMarkers").get()).size, 0);
  assert.equal((await operationRef.get()).data().cursor, 0);
});

test("anchor retention purges unsealed terminal metadata after seven days and sealed after thirty", async () => {
  const { familyRef } = await fixture("anchor-retention");
  const now = new Date("2026-08-06T12:00:00Z");
  const old = (days) => Timestamp.fromDate(new Date(now.getTime() - days * 86400000));
  const rows = {
    unsealedOld: { sealed: false, updated_at: old(8) },
    unsealedOld2: { sealed: false, updated_at: old(9) },
    unsealedOld3: { sealed: false, updated_at: old(10) },
    unsealedFresh: { sealed: false, updated_at: old(6) },
    sealedOld: { sealed: true, updated_at: old(31) },
    sealedOld2: { sealed: true, updated_at: old(32) },
    sealedOld3: { sealed: true, updated_at: old(33) },
    sealedFresh: { sealed: true, updated_at: old(29) },
  };
  for (const [name, fields] of Object.entries(rows)) {
    await familyRef.collection("lifecycleOperations").doc(id(name)).set({
      type: "member-anchor-recalc-v2",
      state: "failedPermanent",
      ...fields,
    });
  }

  const result = await purgeExpiredAnchorRecalculations(DATABASE_ID, now, 4);
  assert.equal(result.deleted, 4);
  const remainingUnsealed = await familyRef.collection("lifecycleOperations")
    .where("sealed", "==", false)
    .where("state", "==", "failedPermanent")
    .get();
  const remainingSealed = await familyRef.collection("lifecycleOperations")
    .where("sealed", "==", true)
    .where("state", "==", "failedPermanent")
    .get();
  assert.equal(remainingUnsealed.size, 2);
  assert.equal(remainingSealed.size, 2);
  assert.equal((await familyRef.collection("lifecycleOperations").doc(id("unsealedFresh")).get()).exists, true);
  assert.equal((await familyRef.collection("lifecycleOperations").doc(id("sealedFresh")).get()).exists, true);
});

test("guide upgrade insert, replay, and delete preserve deterministic Todo identity", async () => {
  const { familyRef, parentId } = await fixture("guide-v2");
  const unrelated = await fixture("guide-v2-unrelated");
  const guideId = id("guide-v2");
  const subscriptionId = `${guideId}__${parentId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  await subscriptionRef.set({
    guide_id: guideId,
    subject_member_id: parentId,
    guide_version: 1,
    guide_hash: "v1",
    anchor_ref: { member_id: parentId, owner_member_id: parentId, kind: "birth_date" },
    active: true,
    updated_at: timestamp(),
  });
  const unrelatedSubscriptionId = `${guideId}__${unrelated.parentId}`;
  const unrelatedTodoId = deterministicTodoId(unrelatedSubscriptionId, "A");
  await unrelated.familyRef.collection("guideSubscriptions").doc(unrelatedSubscriptionId).set({
    guide_id: guideId,
    subject_member_id: unrelated.parentId,
    guide_version: 1,
    guide_hash: "v1",
    active: true,
    updated_at: timestamp(),
  });
  await seedTodo(unrelated.familyRef, unrelatedTodoId, {
    guide_id: guideId,
    subscription_id: unrelatedSubscriptionId,
    source_guide_item_id: "A",
    subject_member_id: unrelated.parentId,
    guide_version: 1,
  });

  const item = (itemId, order) => ({
    id: itemId,
    title: itemId,
    sort_order: order,
    task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { day: order }, windowDuration: { day: 1 } },
  });
  const todoIds = Object.fromEntries(["A", "B", "C", "X"].map((itemId) => [
    itemId,
    deterministicTodoId(subscriptionId, itemId),
  ]));
  for (const [order, itemId] of ["A", "B", "C"].entries()) {
    await seedTodo(familyRef, todoIds[itemId], {
      guide_id: guideId,
      subscription_id: subscriptionId,
      source_guide_item_id: itemId,
      subject_member_id: parentId,
      anchor_ref: { member_id: parentId, owner_member_id: parentId, kind: "birth_date" },
      schedule_rule: item(itemId, order + 1).schedule_rule,
      shift_intent: { kind: "none" },
      guide_version: 1,
    });
  }

  await applyCriticalGuideUpgrade(
    DATABASE_ID,
    guideId,
    { hash: "v2", items: [item("A", 1), item("X", 2), item("B", 3), item("C", 4)] },
    2,
    new Date("2026-08-06T12:00:00Z"),
    { familyId: familyRef.id }
  );
  assert.equal((await familyRef.collection("todos").doc(todoIds.X).get()).exists, true);
  for (const itemId of ["A", "B", "C"]) {
    assert.equal((await familyRef.collection("todos").doc(todoIds[itemId]).get()).exists, true);
  }
  assert.equal((await unrelated.familyRef.collection("guideSubscriptions").doc(unrelatedSubscriptionId).get()).data().guide_version, 1);
  assert.equal((await unrelated.familyRef.collection("todos").doc(unrelatedTodoId).get()).data().guide_version, 1);

  const replay = await applyCriticalGuideUpgrade(
    DATABASE_ID,
    guideId,
    { hash: "v2", items: [item("A", 1), item("X", 2), item("B", 3), item("C", 4)] },
    2,
    new Date("2026-08-06T12:01:00Z"),
    { familyId: familyRef.id }
  );
  assert.deepEqual(replay.results, []);

  await applyCriticalGuideUpgrade(
    DATABASE_ID,
    guideId,
    { hash: "v3", items: [item("A", 1)] },
    3,
    new Date("2026-08-06T12:02:00Z"),
    { familyId: familyRef.id }
  );
  assert.equal((await familyRef.collection("todos").doc(todoIds.A).get()).data().status, "pending");
  for (const itemId of ["X", "B", "C"]) {
    const removed = (await familyRef.collection("todos").doc(todoIds[itemId]).get()).data();
    assert.equal(removed.status, "archived");
    assert.equal(removed.subscription_id, null);
  }

  const deletionActivities = await familyRef.collection("activities")
    .where("action", "==", ".guideUpgradeApplied")
    .get();
  const deletionActivity = deletionActivities.docs
    .map((row) => row.data())
    .find((activity) => activity.after_snapshot?.some((todo) => todo.id === todoIds.B && todo.status === "archived"));
  assert.ok(deletionActivity);

  await applyCriticalGuideUpgrade(
    DATABASE_ID,
    guideId,
    { hash: "v4", items: [item("A", 1), item("B", 2)] },
    4,
    new Date("2026-08-06T12:03:00Z"),
    { familyId: familyRef.id }
  );
  const reintroduced = (await familyRef.collection("todos").doc(todoIds.B).get()).data();
  assert.equal(reintroduced.status, "pending");
  assert.equal(reintroduced.archived_at, null);
  assert.equal(reintroduced.archived_by, null);
  assert.equal(reintroduced.previous_status, null);
});

test("Guide callable receipts replay before stale subscription OCC", async () => {
  const { user, familyRef, childId } = await fixture("guide-callable-replay");
  const guideId = id("guide-callable-replay");
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const initialUpdatedAt = timestamp();
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, guide_version: 1, guide_hash: "v1",
    active: true, revision: 1, updated_at: initialUpdatedAt,
  });
  await db.collection("guides").doc(guideId).set({
    guide_id: guideId, active_version: 2, active_hash: "v2", hash: "v2",
    items: [{
      id: "exact-replay", title: "Exact replay", sort_order: 1,
      schedule_rule: { calendar: "gregorian", distance: { day: 1 } },
    }],
  });

  const upgradePayload = {
    operationId: id("guide-callable-upgrade"), guideId, subjectMemberId: childId, toVersion: 2,
    expectedSubscriptionUpdatedAt: iso(initialUpdatedAt),
  };
  const upgraded = await callable("upgradeGuide", user.idToken, upgradePayload);
  assert.equal(upgraded.response.ok, true, JSON.stringify(upgraded.body));
  const upgradeReplay = await callable("upgradeGuide", user.idToken, {
    ...upgradePayload,
    expectedSubscriptionUpdatedAt: "2000-01-01T00:00:00.000Z",
  });
  assert.equal(upgradeReplay.response.ok, true, JSON.stringify(upgradeReplay.body));
  assert.equal(upgradeReplay.body.data.idempotent, true);

  const unsubscribePayload = {
    operationId: id("guide-callable-unsubscribe"), guideId, subjectMemberId: childId,
    expectedSubscriptionUpdatedAt: iso((await subscriptionRef.get()).data().updated_at),
  };
  const unsubscribed = await callable("unsubscribeGuide", user.idToken, unsubscribePayload);
  assert.equal(unsubscribed.response.ok, true, JSON.stringify(unsubscribed.body));
  const unsubscribeReplay = await callable("unsubscribeGuide", user.idToken, {
    ...unsubscribePayload,
    expectedSubscriptionUpdatedAt: "2000-01-01T00:00:00.000Z",
  });
  assert.equal(unsubscribeReplay.response.ok, true, JSON.stringify(unsubscribeReplay.body));
  assert.equal(unsubscribeReplay.body.data.idempotent, true);
});
test("guide upgrade resumes after a crash between finalizer pages", async () => {
  const { user, familyRef, parentId, childId } = await fixture("guide-finalizer-resume");
  const guideId = id("guide-finalizer-resume");
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionUpdatedAt = timestamp();
  await familyRef.collection("guideSubscriptions").doc(subscriptionId).set({
    guide_id: guideId,
    subject_member_id: childId,
    guide_version: 1,
    guide_hash: "v1",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    active: true,
    updated_at: subscriptionUpdatedAt,
  });
  const guideItems = Array.from({ length: 501 }, (_, index) => ({
    id: `item-${String(index).padStart(3, "0")}`,
    title: `Item ${index}`,
    sort_order: index,
    task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { day: index }, windowDuration: { day: 1 } },
  }));
  for (let offset = 0; offset < 500; offset += 400) {
    const batch = db.batch();
    for (const item of guideItems.slice(offset, Math.min(offset + 400, 500))) {
      const todoId = deterministicTodoId(subscriptionId, item.id);
      batch.set(familyRef.collection("todos").doc(todoId), {
        guide_id: guideId,
        subscription_id: subscriptionId,
        source_guide_item_id: item.id,
        subject_member_id: childId,
        subject_kind: "member",
        anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
        schedule_rule: item.schedule_rule,
        shift_intent: { kind: "none" },
        status: "pending",
        title: item.title,
        window_start: "2026-01-01",
        window_end: "2026-01-01",
        guide_version: 1,
        created_at: timestamp(),
        updated_at: timestamp(),
      });
    }
    await batch.commit();
  }
  const upgradedItems = [guideItems[0], guideItems.at(-1)];
  const operationId = id("guide-finalizer-operation");
  await db.collection("guides").doc(guideId).set({
    guide_id: guideId,
    active_version: 2,
    active_hash: "v2",
    hash: "v2",
    items: upgradedItems,
  });

  let crashPending = true;
  setAnchorRecalculationHooks({
    guideFinalizerPage: async ({ cursor, totalEntries }) => {
      if (cursor > 0 && totalEntries > 498 && crashPending) {
        crashPending = false;
        throw new Error("injected_guide_finalizer_crash");
      }
    },
  });
  await assert.rejects(
    upgradeGuide(
      DATABASE_ID,
      {
        uid: user.uid,
        familyId: familyRef.id,
        actorMemberId: parentId,
        operationId,
        guideId,
        subjectMemberId: childId,
        toVersion: 2,
        expectedSubscriptionUpdatedAt: subscriptionUpdatedAt,
      },
      new Date("2026-08-06T12:00:00Z")
    ),
    /injected_guide_finalizer_crash/
  );
  assert.equal((await familyRef.collection("guideSubscriptions").doc(subscriptionId).get()).data().guide_version, 1);
  const stagedSubscription = (await familyRef.collection("guideSubscriptions").doc(subscriptionId).get()).data();
  await unsubscribeGuide(
    DATABASE_ID,
    {
      uid: user.uid,
      familyId: familyRef.id,
      actorMemberId: parentId,
      operationId: id("guide-finalizer-unsubscribe"),
      guideId,
      subjectMemberId: childId,
      expectedSubscriptionUpdatedAt: stagedSubscription.updated_at,
    },
    new Date("2026-08-06T12:00:30Z")
  );
  await assert.rejects(
    upgradeGuide(
      DATABASE_ID,
      {
        uid: user.uid,
        familyId: familyRef.id,
        actorMemberId: parentId,
        operationId,
        guideId,
        subjectMemberId: childId,
        toVersion: 2,
        expectedSubscriptionUpdatedAt: subscriptionUpdatedAt,
      },
      new Date("2026-08-06T12:00:40Z")
    ),
    /stale_subscription_updated_at/
  );
  setAnchorRecalculationHooks();
  const unsubscribed = (await familyRef.collection("guideSubscriptions").doc(subscriptionId).get()).data();
  assert.equal(unsubscribed.active, false);
  assert.equal(unsubscribed.pending_generation, null);
  const superseded = await familyRef.collection("lifecycleOperations")
    .where("terminal_reason", "==", "subscription_unsubscribed")
    .get();
  assert.equal(superseded.size, 1);
  assert.equal(superseded.docs[0].data().state, "superseded");
  const prematureActivities = await familyRef.collection("activities")
    .where("action", "==", ".guideUpgradeApplied")
    .get();
  assert.equal(prematureActivities.size, 0);
  await familyRef.collection("guideSubscriptions").doc(subscriptionId).update({
    active: true,
    unsubscribed_at: null,
    guide_version: 1,
    updated_at: timestamp(),
  });
  const laterItem = { ...guideItems[0], title: "Later canonical title" };
  await applyCriticalGuideUpgrade(
    DATABASE_ID,
    guideId,
    { hash: "v3", items: [laterItem] },
    3,
    new Date("2026-08-06T12:01:00Z"),
    { familyId: familyRef.id }
  );
  const laterTodo = (await familyRef.collection("todos")
    .doc(deterministicTodoId(subscriptionId, laterItem.id))
    .get()).data();
  assert.equal(laterTodo.title, "Later canonical title");
  const appliedActivities = await familyRef.collection("activities")
    .where("action", "==", ".guideUpgradeApplied")
    .get();
  assert.equal(appliedActivities.size, 1);
});
test("member cascade archives pending only, clears live subscription_id, and preserves provenance", async () => {
  const { familyId, familyRef } = await fixture("cascade");
  const subscriptionId = id("cascade-sub");
  await familyRef.collection("guideSubscriptions").doc(subscriptionId).set({ subject_member_id: "child", guide_id: id("guide"), active: true, updated_at: timestamp() });
  const pendingId = id("pending");
  const doneId = id("done");
  await seedTodo(familyRef, pendingId, { subject_member_id: "child", member_id: "child", subscription_id: subscriptionId });
  await seedTodo(familyRef, doneId, { subject_member_id: "child", member_id: "child", subscription_id: subscriptionId, status: "done" });
  await familyRef.collection("members").doc("child").update({ deleted_at: timestamp() });
  await waitFor(async () => (await read(familyRef.collection("todos").doc(pendingId)))?.status === "archived");
  const pending = await read(familyRef.collection("todos").doc(pendingId));
  const done = await read(familyRef.collection("todos").doc(doneId));
  assert.equal(pending.subscription_id, null);
  assert.equal(done.status, "done");
  assert.equal(done.subscription_id, subscriptionId);
  const rows = await activities(familyRef, pendingId);
  assert.equal(rows.filter((row) => row.action === ".memberDeleted").length, 1);
  assert.equal(rows[0].before_snapshot[0].subscription_id, subscriptionId);
  assert.equal(familyId.startsWith("cascade-family-"), true);
});

test("non-first chain shift uses chronological scope, preserves predecessor, and replays its receipt", async () => {
  const { user, familyRef, parentId } = await fixture("chain-order");
  const subscriptionId = id("ordered-sub");
  await familyRef.collection("guideSubscriptions").doc(subscriptionId).set({
    guide_id: id("ordered-guide"), subject_member_id: parentId, active: true, revision: 1, updated_at: timestamp(),
  });
  const predecessorId = id("predecessor");
  const targetId = id("target");
  const laterId = id("later");
  await seedTodo(familyRef, predecessorId, {
    subscription_id: subscriptionId, window_start: "2026-07-01", window_end: "2026-07-01", sort_order: 10,
  });
  const target = await seedTodo(familyRef, targetId, {
  subscription_id: subscriptionId, window_start: "2026-07-08", window_end: "2026-07-08", sort_order: 20,
  });
  const later = await seedTodo(familyRef, laterId, {
  subscription_id: subscriptionId, window_start: "2026-07-15", window_end: "2026-07-15", sort_order: 30,
  });
  const intent = { kind: "relativeOffset", offset: { year: 0, month: 0, week_of_year: 1, day: 0 } };
  const expected = { [targetId]: iso(target.updated_at), [laterId]: iso(later.updated_at) };
  const operationId = id("chain-replay-op");
  const registered = await clientPatch(`${familyRef.path}/operations/${operationId}`, user.idToken, {
    schema_version: 1, type: "scheduleShift", actor_uid: user.uid, actor_member_id: parentId,
    payload: {
      target_todo_id: targetId, affected_todo_ids: [targetId, laterId], offset: { week_of_year: 1 },
      actor_member_id: parentId,
      expected_updated_at_by_todo_id: { [targetId]: target.updated_at, [laterId]: later.updated_at },
    },
    state: "queued", attempt_count: 0, last_error_code: null, created_at: timestamp(), updated_at: timestamp(),
  });
  assert.equal(registered.ok, true, await registered.text());
  const first = await callable("commitChainShift", user.idToken, {
    operationId,
    targetTodoId: targetId, chainIntent: intent, expectedUpdatedAtByTodoId: expected,
  });
  assert.equal(first.response.ok, true, JSON.stringify(first.body));
  assert.ok(first.body.data, JSON.stringify(first.body));
  assert.deepEqual(first.body.data.updatedTodoIds, [laterId, targetId].sort());
  assert.equal(first.body.data.updatedTodos.length, 2);
  assert.equal(first.body.data.acknowledgedAt, first.body.data.updatedAt);
  const predecessorAfter = await read(familyRef.collection("todos").doc(predecessorId));
  const targetAfter = await read(familyRef.collection("todos").doc(targetId));
  const laterAfter = await read(familyRef.collection("todos").doc(laterId));
  assert.equal(predecessorAfter.window_start, "2026-07-01");
  assert.equal(targetAfter.window_start, "2026-07-15");
  assert.equal(targetAfter.window_end, "2026-07-15");
  assert.deepEqual(targetAfter.shift_intent, intent);
  assert.deepEqual(targetAfter.anchor_offset, intent.offset);
  assert.equal(laterAfter.window_start, "2026-07-22");
  assert.equal(laterAfter.window_end, "2026-07-22");
  assert.deepEqual(laterAfter.shift_intent, intent);
  assert.deepEqual(laterAfter.anchor_offset, intent.offset);
  assert.deepEqual(first.body.data.updatedTodos.map((todo) => todo.id).sort(), [laterId, targetId].sort());
  const rows = await activities(familyRef, targetId);
  assert.equal(rows.length, 1);
  assert.deepEqual(rows[0].target_todo_ids, [laterId, targetId].sort());
  const bound = JSON.parse(rows[0].request_binding.canonical_request);
  assert.equal(bound.target_todo_id, targetId);
  assert.deepEqual(Object.keys(bound.expected_updated_at_by_todo_id).sort(), [laterId, targetId].sort());
  const replay = await callable("commitChainShift", user.idToken, {
    operationId: id("chain-replay-op"),
    targetTodoId: targetId, chainIntent: intent, expectedUpdatedAtByTodoId: expected,
  });
  assert.equal(replay.response.ok, true, JSON.stringify(replay.body));
  assert.equal(replay.body.data.replayed, true);
  assert.deepEqual(replay.body.data.updatedTodos, first.body.data.updatedTodos);
  assert.equal(replay.body.data.acknowledgedAt, first.body.data.acknowledgedAt);
  assert.equal((await activities(familyRef, targetId)).length, 1);
});

test("custom Todo creation writes canonical fields, exact Activity, and idempotent replay", async () => {
  const { user, familyRef, parentId } = await fixture("custom");
  const payload = {
    operationId: id("custom-operation"), title: "  Custom task  ", subjectKind: "member", memberIds: [parentId],
    windowStart: "2026-07-10", windowEnd: "2026-07-12", precision: "day", dueAt: "2026-07-10T09:00:00.000Z",
  };
  const first = await callable("createCustomTodos", user.idToken, payload);
  assert.equal(first.response.ok, true, JSON.stringify(first.body));
  assert.equal(first.body.data.createdTodos.length, 1);
  const createdId = first.body.data.createdTodos[0].id;
  const todo = await read(familyRef.collection("todos").doc(createdId));
  for (const field of ["id", "title", "subject_kind", "subject_member_id", "guide_id", "subscription_id",
    "source_guide_id", "source_guide_item_id", "guide_version", "anchor_ref", "anchor_offset", "schedule_rule",
    "shift_intent", "window_start", "window_end", "precision", "due_at", "status", "memo", "completed_at",
    "archived_at", "archived_by", "deleted_at", "pending_purge_at", "previous_status", "task_type", "sort_order",
    "created_at", "updated_at", "updated_by", "completed_by"]) assert.ok(field in todo, `missing canonical field ${field}`);
  assert.equal(todo.title, "Custom task");
  assert.equal(todo.subject_kind, "member");
  assert.equal(todo.subject_member_id, parentId);
  assert.equal(todo.window_start, payload.windowStart);
  assert.equal(todo.window_end, payload.windowEnd);
  assert.deepEqual(todo.shift_intent, { kind: "pinned", start: payload.windowStart, end: payload.windowEnd, precision: "day" });
  assert.equal(iso(todo.due_at), payload.dueAt);
  const activitySnapshot = await familyRef.collection("activities").doc(first.body.data.activityId).get();
  assert.equal(activitySnapshot.exists, true);
  const activity = activitySnapshot.data();
  assert.deepEqual(activity.target_todo_ids, [createdId]);
  assert.deepEqual(activity.before_snapshot, []);
  assert.deepEqual(activity.after_snapshot.map((snapshot) => snapshot.id), [createdId]);
  assert.equal(iso(activity.after_snapshot[0].updated_at), first.body.data.createdTodos[0].updated_at);
  assert.equal(activity.action, ".todoCreated");
  assert.equal(activity.operation_id, payload.operationId);
  const replay = await callable("createCustomTodos", user.idToken, payload);
  assert.equal(replay.response.ok, true, JSON.stringify(replay.body));
  assert.equal(replay.body.data.replayed, true);
  assert.deepEqual(replay.body.data.createdTodos, first.body.data.createdTodos);
  assert.equal(replay.body.data.acknowledgedAt, first.body.data.acknowledgedAt);
  assert.equal((await familyRef.collection("activities").where("operation_id", "==", payload.operationId).get()).size, 1);
  const todoCountBeforeInvalid = (await familyRef.collection("todos").get()).size;
  const invalid = await expectError("createCustomTodos", user.idToken, {
    operationId: id("invalid"), title: "bad", subjectKind: "family", memberIds: [parentId],
    windowStart: "2026-07-10", windowEnd: "2026-07-10",
  }, "INVALID_ARGUMENT");
  assert.equal(invalid.response.ok, false);
  assert.equal((await familyRef.collection("todos").get()).size, todoCountBeforeInvalid);
  const unauthenticated = await expectError("createCustomTodos", null, payload, "UNAUTHENTICATED");
  assert.equal(unauthenticated.response.ok, false);
});

test("restoreMember restores member-only and cascaded Todos with revision and replay", async () => {
  const { user, familyRef, childId } = await fixture("restore-member");
  const memberRef = familyRef.collection("members").doc(childId);
  await memberRef.update({ archived_at: timestamp(), archived_by: "test", revision: 4 });
  const first = await callable("restoreMember", user.idToken, {
    memberId: childId, restoreTodos: false, expectedMemberRevision: 4,
  });
  assert.equal(first.response.ok, true, JSON.stringify(first.body));
  assert.ok(first.body.data, JSON.stringify(first.body));
  assert.equal((await read(memberRef)).archived_at, null);
  const replay = await callable("restoreMember", user.idToken, {
    memberId: childId, restoreTodos: false, expectedMemberRevision: 4,
  });
  assert.equal(replay.response.ok, true, JSON.stringify(replay.body));
  assert.equal(replay.body.data.replayed, true);
  assert.equal(replay.body.data.revision, 5);
  assert.equal((await read(memberRef)).archived_by, null);

  const cascade = await fixture("restore-cascade");
  const cascadeMemberRef = cascade.familyRef.collection("members").doc(cascade.childId);
  await cascadeMemberRef.update({ archived_at: timestamp(), archived_by: "test", revision: 2 });
  const archivedTodoId = id("restore-candidate");
  const archivedTodo = await seedTodo(cascade.familyRef, archivedTodoId, {
    subject_member_id: cascade.childId, member_id: cascade.childId, status: "archived", previous_status: "pending",
    archived_at: timestamp(), pending_purge_at: null,
    member_archive_provenance: { member_id: cascade.childId, operation_id: id("archive") },
  });
  const restore = await callable("restoreMember", cascade.user.idToken, {
    memberId: cascade.childId, restoreTodos: true, expectedMemberRevision: 2,
  });
  assert.equal(restore.response.ok, true, JSON.stringify(restore.body));
  assert.equal(restore.body.data.revision, 3);
  const restoredMember = await read(cascadeMemberRef);
  const restoredTodo = await read(cascade.familyRef.collection("todos").doc(archivedTodoId));
  assert.equal(restoredMember.archived_at, null);
  assert.equal(restoredMember.revision, 3);
  assert.equal(restoredMember.archived_by, null);
  assert.equal(restoredTodo.status, archivedTodo.previous_status);
  assert.equal(restoredTodo.member_archive_provenance, null);
  const restoreActivity = await cascade.familyRef.collection("activities").where("action", "==", ".memberRestored").get();
  assert.equal(restoreActivity.size, 2);
  assert.equal(restoreActivity.docs.some((doc) => doc.data().target_member_ids?.includes(cascade.childId)), true);
  const restoreReplay = await callable("restoreMember", cascade.user.idToken, {
    memberId: cascade.childId, restoreTodos: true, expectedMemberRevision: 2,
  });
  assert.equal(restoreReplay.response.ok, true, JSON.stringify(restoreReplay.body));
  assert.equal(restoreReplay.body.data.replayed, true);
  assert.equal((await cascade.familyRef.collection("activities").where("action", "==", ".memberRestored").get()).size, 2);
});

test("REQ-003 and REQ-014 createFamilyInvite waits for callable authorization and writes both lookup fields", async () => {
  const { user, familyId, familyRef } = await fixture("invite");
  const unauthenticated = await expectError("createFamilyInvite", null, { familyId }, "UNAUTHENTICATED");
  assert.equal(unauthenticated.response.ok, false);

  const unrelated = await authenticatedUser("invite-unrelated");
  const unauthorized = await expectError("createFamilyInvite", unrelated.idToken, { familyId }, "PERMISSION_DENIED");
  assert.equal(unauthorized.response.ok, false);

  const invitesBeforeInactiveAttempt = await familyRef.collection("invites").get();
  const codesBeforeInactiveAttempt = await db.collection("inviteShortCodes").get();
  await familyRef.update({ active_parent_user_ids: [] });
  const inactiveParent = await expectError(
    "createFamilyInvite",
    user.idToken,
    { familyId },
    "PERMISSION_DENIED",
  );
  assert.equal(inactiveParent.response.ok, false);
  assert.equal((await familyRef.collection("invites").get()).size, invitesBeforeInactiveAttempt.size);
  assert.equal((await db.collection("inviteShortCodes").get()).size, codesBeforeInactiveAttempt.size);
  await familyRef.update({ active_parent_user_ids: [user.uid] });

  const created = await callable("createFamilyInvite", user.idToken, { familyId });
  assert.equal(created.response.ok, true, JSON.stringify(created.body));
  const { token, shortCode, expiresAt } = created.body.data;
  assert.match(token, /^[A-Za-z0-9_-]{43}$/);
  assert.match(shortCode, /^\d{6}$/);
  assert.equal(typeof expiresAt, "string");

  const invite = await read(familyRef.collection("invites").doc(token));
  assert.equal(invite.token, token);
  assert.equal(invite.family_id, familyId);
  assert.equal(invite.created_by, user.uid);
  assert.equal(invite.short_code, shortCode);
  assert.equal(invite.used, false);
  assert.equal(invite.used_by, null);
  assert.equal(invite.expires_at.toDate().toISOString(), expiresAt);
  assert.equal(invite.expires_at.toDate().getTime() - invite.created_at.toDate().getTime(), 7 * 24 * 60 * 60 * 1000);

  const lookupUnauthenticated = await expectError("lookupFamilyInvite", null, { token }, "UNAUTHENTICATED");
  assert.equal(lookupUnauthenticated.response.ok, false);
  const lookupByToken = await callable("lookupFamilyInvite", user.idToken, { token });
  assert.equal(lookupByToken.response.ok, true, JSON.stringify(lookupByToken.body));
  assert.deepEqual(lookupByToken.body.data, {
    token, familyId, shortCode, createdBy: user.uid, expiresAt, used: false,
  });
  const lookupByShortCode = await callable("lookupFamilyInvite", user.idToken, { shortCode });
  assert.equal(lookupByShortCode.response.ok, true, JSON.stringify(lookupByShortCode.body));
  assert.deepEqual(lookupByShortCode.body.data, lookupByToken.body.data);
  const invalidLookup = await expectError("lookupFamilyInvite", user.idToken, { token: id("missing-invite") }, "NOT_FOUND");
  assert.equal(invalidLookup.response.ok, false);

  const tokenLookup = await db.collectionGroup("invites")
    .where("token", "==", token)
    .where("used", "==", false)
    .get();
  const shortCodeLookup = await db.collectionGroup("invites")
    .where("short_code", "==", shortCode)
    .where("used", "==", false)
    .get();
  assert.equal(tokenLookup.size, 1);
  assert.equal(shortCodeLookup.size, 1);
  const joiner = await authenticatedUser("invite-joiner");
  await db.collection("users").doc(joiner.uid).set({
    uid: joiner.uid,
    family_id: null,
    member_id: null,
    created_at: timestamp(),
    updated_at: timestamp(),
  });
  const unauthorizedAccept = await expectError("acceptJoinFamily", unrelated.idToken, {
    familyId,
    userId: joiner.uid,
    inviteToken: token,
    children: [],
  }, "PERMISSION_DENIED");
  assert.equal(unauthorizedAccept.response.ok, false);

  const accepted = await callable("acceptJoinFamily", joiner.idToken, {
    familyId,
    userId: joiner.uid,
    inviteToken: token,
    children: [],
  });
  assert.equal(accepted.response.ok, true, JSON.stringify(accepted.body));
  const usedInvite = await read(familyRef.collection("invites").doc(token));
  assert.equal(usedInvite.used, true);
  assert.equal(usedInvite.used_by, joiner.uid);

  const second = await callable("createFamilyInvite", user.idToken, { familyId });
  assert.equal(second.response.ok, true, JSON.stringify(second.body));
  assert.notEqual(second.body.data.token, token);
  assert.notEqual(second.body.data.shortCode, shortCode);
  await familyRef.collection("invites").doc(second.body.data.token).update({
    expires_at: Timestamp.fromDate(new Date(Date.now() - 1000)),
  });
  const expiredLookup = await expectError(
    "lookupFamilyInvite",
    user.idToken,
    { token: second.body.data.token },
    "FAILED_PRECONDITION",
  );
  assert.equal(expiredLookup.response.ok, false);
});

test("archiveMember authorizes family scope, rejects direct lifecycle writes, and is idempotent", async () => {
  const { user, familyId, familyRef, childId } = await fixture("archive-member");
  const memberRef = familyRef.collection("members").doc(childId);
  const directWrite = await clientPatch(`family/${familyId}/members/${childId}`, user.idToken, {
    archived_at: timestamp(), archived_by: user.uid, deletion_reason: "memberArchived", updated_at: timestamp(),
  });
  assert.equal(directWrite.status, 403);
  assert.equal((await read(memberRef)).archived_at, null);

  const unrelated = await fixture("archive-member-unrelated");
  const crossFamily = await expectError("archiveMember", unrelated.user.idToken, {
    familyId,
    memberId: childId,
    reason: "memberArchived",
  }, "PERMISSION_DENIED");
  assert.equal(crossFamily.response.ok, false);
  assert.equal((await read(memberRef)).archived_at, null);

  const archived = await callable("archiveMember", user.idToken, {
    familyId,
    memberId: childId,
    reason: "memberArchived",
  });
  assert.equal(archived.response.ok, true, JSON.stringify(archived.body));
  assert.equal(archived.body.data.replayed, false);
  const member = await read(memberRef);
  assert.equal(member.archived_by, user.uid);
  assert.equal(member.deletion_reason, "memberArchived");
  assert.equal(member.revision, 1);
  assert.ok(member.archived_at);

  const replay = await callable("archiveMember", user.idToken, {
    familyId,
    memberId: childId,
    reason: "memberArchived",
  });
  assert.equal(replay.response.ok, true, JSON.stringify(replay.body));
  assert.equal(replay.body.data.replayed, true);
  assert.equal((await read(memberRef)).revision, 1);
});

test("REQ-012 terminal operation cleanup deletes stale terminal documents and preserves queued readback", async () => {
  const { familyRef } = await fixture("terminal-cleanup");
  const cleanupNow = new Date("2026-07-13T12:00:00.000Z");
  const operations = {
    acknowledgedFirst: familyRef.collection("operations").doc(id("acknowledged-first")),
    acknowledgedSecond: familyRef.collection("operations").doc(id("acknowledged-second")),
    rejected: familyRef.collection("operations").doc(id("rejected")),
    queued: familyRef.collection("operations").doc(id("queued")),
    boundary: familyRef.collection("operations").doc(id("boundary")),
    fresh: familyRef.collection("operations").doc(id("fresh")),
  };
  const batch = db.batch();
  batch.set(operations.acknowledgedFirst, {
    state: "acknowledged", updated_at: Timestamp.fromDate(new Date("2026-07-05T11:59:59.999Z")),
  });
  batch.set(operations.acknowledgedSecond, {
    state: "acknowledged", updated_at: Timestamp.fromDate(new Date("2026-07-04T12:00:00.000Z")),
  });
  batch.set(operations.rejected, {
    state: "rejected", updated_at: Timestamp.fromDate(new Date("2026-07-05T11:59:59.999Z")),
  });
  batch.set(operations.queued, {
    state: "queued", updated_at: Timestamp.fromDate(new Date("2026-06-01T12:00:00.000Z")),
  });
  batch.set(operations.boundary, {
    state: "acknowledged", updated_at: Timestamp.fromDate(new Date("2026-07-06T12:00:00.000Z")),
  });
  batch.set(operations.fresh, {
    state: "rejected", updated_at: Timestamp.fromDate(new Date("2026-07-12T12:00:00.000Z")),
  });
  await batch.commit();

  const cleanup = await purgeExpiredTerminalOperations(DATABASE_ID, cleanupNow, 2);
  assert.equal(cleanup.deletedCount, 3);
  assert.equal(cleanup.chunkCount, 2);
  assert.equal(cleanup.cutoff, "2026-07-06T12:00:00.000Z");
  assert.equal(await read(operations.acknowledgedFirst), null);
  assert.equal(await read(operations.acknowledgedSecond), null);
  assert.equal(await read(operations.rejected), null);
  assert.equal((await read(operations.queued)).state, "queued");
  assert.equal((await read(operations.boundary)).state, "acknowledged");
  assert.equal((await read(operations.fresh)).state, "rejected");
});
test("explicit default database callable is accepted by the emulator harness", async () => {
  const { user, familyRef } = await fixture("default-db");
  const todoId = id("default-todo");
  const todo = await seedTodo(familyRef, todoId);
  const result = await callable("commitChainShift", user.idToken, {
    operationId: id("default-chain-op"),
    databaseId: "(default)", targetTodoId: todoId,
    chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" },
    expectedUpdatedAtByTodoId: { [todoId]: iso(todo.updated_at) },
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
});
test("anchor recovery partitions non-anchor fields, anchor sources, and terminal phase races", async () => {
  const { familyId, familyRef, childId } = await fixture("anchor-terminal-partition");
  const memberRef = familyRef.collection("members").doc(childId);
  const before = await read(memberRef);
  assert.equal((await recalculateMemberAnchors(
    DATABASE_ID, familyId, childId, before, { ...before, name: "Renamed", gender: "female" }, id("non-anchor"),
  )).state, "ignored");

  for (const [field, patch, kind] of [
    ["birth_date", { birth_date: Timestamp.fromDate(new Date("2019-01-01T00:00:00Z")) }, "birth_date"],
    ["is_born", { is_born: false }, "birth_date"],
    ["anchors", { anchors: [{ kind: "due_date", member_id: childId, date: "2019-02-01" }] }, "due_date"],
  ]) {
    const todoId = id(`anchor-source-${field}`);
    await seedTodo(familyRef, todoId, {
      subject_member_id: childId, anchor_ref: { owner_member_id: childId, kind },
      schedule_rule: { calendar: "gregorian", distance: { day: 1 } }, shift_intent: { kind: "none" },
    });
    const after = { ...before, ...patch };
    await memberRef.set(after);
    let result = await recalculateMemberAnchors(DATABASE_ID, familyId, childId, before, after, id(`anchor-${field}`));
    while (!["completed", "superseded", "failedPermanent"].includes(result.state)) {
      result = await resumeAnchorRecalculation(DATABASE_ID, familyId, result.operationId);
    }
    assert.equal(result.state, "completed");
    const expectedWindowStart = field === "anchors" ? "2019-02-02"
      : (field === "birth_date" ? "2019-01-02" : "2018-01-02");
    assert.equal((await read(familyRef.collection("todos").doc(todoId))).window_start, expectedWindowStart);
    await memberRef.set(before);
  }

  const terminalCases = [
    ["generation", "archived_at", "member_archived"],
    ["effect", "deleted_at", "member_deleted"],
    ["finalizer", "missing", "member_missing"],
  ];
  for (const [phase, terminalField, reason] of terminalCases) {
    const eventId = id(`anchor-terminal-${phase}`);
    const todoId = id(`anchor-terminal-todo-${phase}`);
    await seedTodo(familyRef, todoId, {
      subject_member_id: childId, anchor_ref: { owner_member_id: childId, kind: "birth_date" },
      schedule_rule: { calendar: "gregorian", distance: { day: 1 } }, shift_intent: { kind: "none" },
    });
    if (phase === "effect") {
      const batch = db.batch();
      for (let index = 0; index < 400; index += 1) {
        const extraId = id(`anchor-effect-extra-${index}`);
        batch.set(familyRef.collection("todos").doc(extraId), {
          title: extraId,
          status: "pending",
          subject_member_id: childId,
          member_id: childId,
          subscription_id: null,
          window_start: "2026-07-01",
          window_end: "2026-07-01",
          precision: "day",
          anchor_ref: { owner_member_id: childId, kind: "birth_date" },
          schedule_rule: { calendar: "gregorian", distance: { day: 1 } },
          shift_intent: { kind: "none" },
          created_at: timestamp(),
          updated_at: timestamp(),
        });
      }
      await batch.commit();
    }
    const changed = { ...before, birth_date: Timestamp.fromDate(new Date("2019-03-01T00:00:00Z")) };
    await memberRef.set(changed);
    let stop = true;
    setAnchorRecalculationHooks({
      generationPage: async () => {
        if (phase === "generation" && stop) { stop = false; throw new Error("pause_generation"); }
      },
      effectChunk: async ({ cursor }) => {
        if (phase === "effect" && cursor > 0 && stop) { stop = false; throw new Error("pause_effect"); }
      },
      finalizerCommit: async () => {
        if (phase === "finalizer" && stop) { stop = false; throw new Error("pause_finalizer"); }
      },
    });
    await recalculateMemberAnchors(DATABASE_ID, familyId, childId, before, changed, eventId);
    const operation = (await familyRef.collection("lifecycleOperations").where("event_id", "==", eventId).get()).docs[0];
    while ((await operation.ref.get()).data().state === "generatingTargets") {
      await resumeAnchorRecalculation(DATABASE_ID, familyId, operation.id);
    }
    if (phase === "effect") {
      await resumeAnchorRecalculation(DATABASE_ID, familyId, operation.id);
      const intermediate = await read(operation.ref);
      assert.ok(intermediate.cursor > 0);
      assert.ok((await familyRef.collection("lifecycleMarkers").where("operation_id", "==", operation.id).get()).size > 0);
    } else if (phase === "finalizer") {
      await resumeAnchorRecalculation(DATABASE_ID, familyId, operation.id);
    }
    if (terminalField === "missing") await memberRef.delete();
    else await memberRef.update({ [terminalField]: timestamp() });
    const resumed = await resumeAnchorRecalculation(DATABASE_ID, familyId, operation.id);
    const terminal = await read(operation.ref);
    assert.equal(resumed.state, "superseded");
    assert.equal(terminal.terminal_reason, reason);
    assert.equal((await familyRef.collection("activities").where("operation_id", "==", operation.id).get()).size, 0);
    if (terminalField === "missing") await memberRef.set(before);
    else await memberRef.set(before);
    setAnchorRecalculationHooks();
  }
});

test("guide staged insert interruption replays exact operation without duplicate Todo or Activity", async () => {
  const { user, familyRef, childId } = await fixture("guide-staged-interruption");
  const guideId = id("guide-staged-interruption");
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const updatedAt = timestamp();
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, guide_version: 1, guide_hash: "v1",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" }, active: true, updated_at: updatedAt,
  });
  await db.collection("guides").doc(guideId).set({
    guide_id: guideId, active_version: 2, active_hash: "v2", hash: "v2",
    items: [{ id: "staged-item", title: "Staged item", sort_order: 1,
      schedule_rule: { calendar: "gregorian", distance: { day: 1 } } }],
  });
  const payload = {
    uid: user.uid, familyId: familyRef.id, actorMemberId: "parent", operationId: id("guide-stage-op"),
    guideId, subjectMemberId: childId, toVersion: 2, expectedSubscriptionUpdatedAt: updatedAt,
  };
  let interrupted = true;
  setAnchorRecalculationHooks({
    guideFinalizerPage: async () => {
      if (interrupted) { interrupted = false; throw new Error("interrupt_after_staging"); }
    },
  });
  await assert.rejects(upgradeGuide(DATABASE_ID, payload), /interrupt_after_staging/);
  const todoId = deterministicTodoId(subscriptionId, "staged-item");
  const staged = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(staged.pending_generation.status, "hidden");
  assert.equal((await familyRef.collection("lifecycleMarkers").get()).size > 0, true);
  setAnchorRecalculationHooks();
  await upgradeGuide(DATABASE_ID, { ...payload, expectedSubscriptionUpdatedAt: "2000-01-01T00:00:00.000Z" });
  const inserted = await read(familyRef.collection("todos").doc(todoId));
  assert.equal((await familyRef.collection("todos").doc(todoId).get()).exists, true);
  assert.equal(inserted.status, "pending");
  assert.equal(inserted.pending_generation, null);
  assert.equal(inserted.archived_at ?? null, null);
  assert.equal(inserted.deleted_at ?? null, null);
  assert.equal((await familyRef.collection("todos").where("subscription_id", "==", subscriptionId).get()).size, 1);
  assert.equal((await familyRef.collection("activities").where("action", "==", ".guideUpgradeApplied").get()).size, 1);
});
