const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const admin = require("firebase-admin");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");
const {
  purgeExpiredTerminalOperations,
  recalculateMemberAnchors,
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  deterministicTodoId,
} = require("../src/firestore-adapter");
const { deterministicMarkerId } = require("../src/lifecycle-operations");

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
  await expectError("commitChainShift", user.idToken, { operationId: id("outside-op"), targetTodoId: id("outside"), chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" }, expectedUpdatedAtByTodoId: {} }, "FAILED_PRECONDITION");
  await expectError("commitChainShift", user.idToken, { operationId: id("stale-op"), targetTodoId: todoId, chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" }, expectedUpdatedAtByTodoId: { [todoId]: new Date(0).toISOString() } }, "FAILED_PRECONDITION");
  assert.deepEqual(await read(ref), before);
  assert.equal(seeded.status, "pending");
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
  const intent = { kind: "relativeOffset", offset: { week_of_year: 1 } };
  const expected = { [targetId]: iso(target.updated_at), [laterId]: iso(later.updated_at) };
  const first = await callable("commitChainShift", user.idToken, {
    operationId: id("chain-replay-op"),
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
test("anchor recovery partitions non-anchor, every anchor source, and terminal operation races", async () => {
  const { familyId, familyRef, childId } = await fixture("anchor-recovery");
  const memberRef = familyRef.collection("members").doc(childId);
  const baseMember = await read(memberRef);
  const anchorTodos = [
    ["birth-date", { kind: "birth_date", owner_member_id: childId }],
    ["is-born", { kind: "birth_date", owner_member_id: childId }],
    ["anchors", { kind: "due_date", owner_member_id: childId }],
  ];
  for (const [suffix, anchorRef] of anchorTodos) {
    await seedTodo(familyRef, id(`anchor-${suffix}`), {
      subject_member_id: childId, member_id: childId, anchor_ref: anchorRef,
      schedule_rule: { distance: { day: 1 } }, shift_intent: { kind: "none" },
    });
  }

  const untouched = await recalculateMemberAnchors("(default)", familyId, childId, baseMember, {
    ...baseMember, name: "Renamed", gender: "female",
  });
  assert.deepEqual(untouched.updatedTodoIds, []);

  const anchorCases = [
    ["birth_date", { ...baseMember, birth_date: Timestamp.fromDate(new Date("2018-02-01T00:00:00Z")) }, "anchor-birth-date", "2018-02-02"],
    ["is_born", { ...baseMember, is_born: true }, "anchor-is-born", "2018-01-02"],
    ["anchors", { ...baseMember, anchors: [{ kind: "due_date", member_id: childId, date: "2018-03-01" }] }, "anchor-anchors", "2018-03-02"],
  ];
  for (const [field, after, prefix, expectedWindow] of anchorCases) {
    const result = await recalculateMemberAnchors("(default)", familyId, childId, baseMember, after);
    const updated = result.updatedTodoIds.filter((todoId) => todoId.includes(prefix));
    assert.equal(updated.length, 1, `${field} must recalculate only its anchored Todo`);
    assert.equal((await read(familyRef.collection("todos").doc(updated[0]))).window_start, expectedWindow);
  }

  const terminalCases = [
    ["generation", "archived", "target_archived"],
    ["effect", "deleted", "target_deleted"],
    ["finalizer", "missing", "target_missing"],
  ];
  for (const [phase, terminalState, reason] of terminalCases) {
    const todoId = id(`anchor-race-${phase}`);
    await seedTodo(familyRef, todoId);
    const operation = await createLifecycleOperation(
      "(default)", familyId, "anchor-recovery", [todoId], { [todoId]: `hash-${phase}` },
      new Date("2026-08-06T12:00:00Z"), { subject: `${childId}-${phase}` },
    );
    let effects = 0;
    if (phase !== "generation") {
      const claimed = await claimLifecycleOperationChunk("(default)", familyId, operation.operationId, "anchor-recovery", (transaction, target, root) => {
        effects += 1;
        transaction.update(root.collection("todos").doc(target.targetId), { effect_marker: phase });
        return 1;
      });
      assert.equal(claimed.cursor, 1);
      assert.equal((await read(familyRef.collection("lifecycleMarkers").doc(
        deterministicMarkerId(operation.operationId, todoId),
      )))?.status, "complete");
      if (phase === "finalizer") assert.equal(claimed.state, "finalizing");
    }
    if (terminalState === "missing") await familyRef.collection("todos").doc(todoId).delete();
    else if (terminalState === "deleted") await familyRef.collection("todos").doc(todoId).update({ deleted_at: timestamp() });
    else await familyRef.collection("todos").doc(todoId).update({ status: "archived" });
    const failed = await permanentlyFailLifecycleOperation(
      "(default)", familyId, operation.operationId, new Error(reason),
    );
    assert.equal(failed.state, "failedPermanent");
    const terminal = await read(familyRef.collection("lifecycleOperations").doc(operation.operationId));
    assert.equal(terminal.targetCount, 1);
    assert.equal(terminal.counters.markers, phase === "generation" ? 0 : 1);
    assert.equal(terminal.failure.message, reason);
    const resumed = await claimLifecycleOperationChunk("(default)", familyId, operation.operationId, "anchor-recovery", () => {
      effects += 1;
      return 1;
    });
    assert.equal(resumed.state, "failedPermanent");
    assert.equal(effects, phase === "generation" ? 0 : 1, `${phase} must not apply another Todo effect`);
  }
});

test("guide staged insert interruption replays one deterministic pending Todo without duplicate Activity", async () => {
  const { familyId, familyRef, parentId } = await fixture("guide-staged-replay");
  const subscriptionId = id("guide-staged-subscription");
  const todoId = deterministicTodoId(subscriptionId, "new-item");
  const operation = await createLifecycleOperation(
    "(default)", familyId, "guide-upgrade-staged-insert", [todoId], { [todoId]: "new-item-hash" },
    new Date("2026-08-06T12:00:00Z"), { subject: subscriptionId, guideVersion: 2, publicationHash: "guide-v2" },
  );
  const payload = {
    id: todoId, guide_id: id("guide-staged"), subscription_id: subscriptionId, source_guide_item_id: "new-item",
    subject_member_id: parentId, subject_kind: "member", title: "Inserted guide Todo",
    status: "pending", window_start: "2026-08-07", window_end: "2026-08-07", precision: "day",
    shift_intent: { kind: "none" }, created_at: timestamp(), updated_at: timestamp(), updated_by: "system",
  };
  const staged = await claimLifecycleOperationChunk("(default)", familyId, operation.operationId, "guide-upgrade", (transaction, target, root) => {
    transaction.set(root.collection("todos").doc(target.targetId), {
      ...payload,
      pending_generation: { operation_id: operation.operationId, version: 2, hash: "new-item-hash", status: "hidden", payload },
    });
    return 1;
  });
  assert.equal(staged.state, "finalizing");
  assert.equal(staged.cursor, 1);
  assert.equal((await read(familyRef.collection("lifecycleMarkers").doc(
    deterministicMarkerId(operation.operationId, todoId),
  )))?.status, "complete");
  assert.equal((await read(familyRef.collection("todos").doc(todoId))).pending_generation.operation_id, operation.operationId);
  const replayedStage = await claimLifecycleOperationChunk("(default)", familyId, operation.operationId, "guide-upgrade", () => {
    assert.fail("replay must not restage an already marked Todo");
  });
  assert.equal(replayedStage.state, "finalizing");

  const finalize = async () => finalizeLifecycleOperation("(default)", familyId, operation.operationId, async (transaction, root) => {
    transaction.set(root.collection("todos").doc(todoId), { ...payload, pending_generation: null, generation_operation_id: operation.operationId }, { merge: true });
    transaction.create(root.collection("activities").doc(`${operation.operationId}-guide-finalize`), {
      action: ".guideUpgradeApplied", target_todo_ids: [todoId], created_at: timestamp(), acknowledged_at: timestamp(),
    });
  });
  assert.equal((await finalize()).state, "completed");
  assert.equal((await finalize()).state, "completed");
  const inserted = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(inserted.id, todoId);
  assert.equal(inserted.status, "pending");
  assert.equal(inserted.pending_generation, null);
  assert.equal(inserted.archived_at ?? null, null);
  assert.equal(inserted.deleted_at ?? null, null);
  assert.equal((await activities(familyRef, todoId)).filter((row) => row.action === ".guideUpgradeApplied").length, 1);
  assert.equal((await familyRef.collection("todos").where("subscription_id", "==", subscriptionId).get()).size, 1);
});
