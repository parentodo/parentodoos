const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const admin = require("firebase-admin");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");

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

async function seedGuide(guideId, items, overrides = {}) {
  const value = { guide_id: guideId, version: 1, active_version: 1, hash: `hash-${guideId}`,
    update_policy: "normal", generation_complete: true, items, updated_at: timestamp(), ...overrides };
  await db.collection("guides").doc(guideId).set(value);
  return value;
}

function guideItem(itemId, day = 1) {
  return { id: itemId, title: `Item ${itemId}`, task_type: "task", anchor_ref: { kind: "birth_date" },
    schedule_rule: { calendar: "gregorian", month: 1, day } };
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

test.after(async () => { await app.delete(); });

test("auth, scope, schema, stale revision rejection leaves seeded Todo unchanged", async () => {
  const { user, familyRef } = await fixture("reject");
  const todoId = id("reject-todo");
  const seeded = await seedTodo(familyRef, todoId, { subscription_id: id("sub") });
  const ref = familyRef.collection("todos").doc(todoId);
  const before = await read(ref);
  await expectError("commitChainShift", null, {}, "UNAUTHENTICATED");
  await expectError("commitChainShift", user.idToken, { targetTodoId: todoId, chainIntent: {}, expectedUpdatedAtByTodoId: {} }, "INVALID_ARGUMENT");
  await expectError("commitChainShift", user.idToken, { targetTodoId: id("outside"), chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" }, expectedUpdatedAtByTodoId: {} }, "FAILED_PRECONDITION");
  await expectError("commitChainShift", user.idToken, { targetTodoId: todoId, chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" }, expectedUpdatedAtByTodoId: { [todoId]: new Date(0).toISOString() } }, "FAILED_PRECONDITION");
  assert.deepEqual(await read(ref), before);
  assert.equal(seeded.status, "pending");
});

test("authenticated chain shift persists canonical dates and one deterministic Activity", async () => {
  const { user, familyRef } = await fixture("chain");
  const todoId = id("chain-todo");
  const seeded = await seedTodo(familyRef, todoId, { subscription_id: id("sub") });
  const result = await callable("commitChainShift", user.idToken, {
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
  let result = await callable("transitionTodoStatus", user.idToken, { todoId, targetStatus: "done", expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  todo = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(todo.status, "done");
  assert.equal(typeof todo.completed_at?.toDate, "function");
  assert.equal(todo.completed_by, parentId);
  const completedAt = iso(todo.completed_at);
  result = await callable("archiveTodo", user.idToken, { todoId, expectedUpdatedAt: iso(todo.updated_at) });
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
  result = await callable("restoreTodo", user.idToken, { todoId, expectedUpdatedAt: iso(todo.updated_at) });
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
  result = await callable("hardDeleteExpiredTodo", user.idToken, { todoId: expiringId, expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  assert.equal(await read(familyRef.collection("todos").doc(expiringId)), null);
});

test("Guide subscribe/resubscribe/unsubscribe uses subjectMemberId, version/hash pointers, and idempotency", async () => {
  const { user, familyRef, parentId } = await fixture("guide");
  const guideId = id("guide");
  const item = guideItem("item-1");
  const guide = await seedGuide(guideId, [item]);
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(`${guideId}__${parentId}`);
  let result = await callable("subscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: null });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  let subscription = await read(subscriptionRef);
  assert.equal(subscription.guide_version, guide.version);
  assert.equal(subscription.guide_hash, guide.hash);
  assert.equal(subscription.active, true);
  assert.equal(subscription.anchor_ref.owner_member_id, parentId);
  const revision = subscription.revision;
  const updatedAt = iso(subscription.updated_at);
  const beforeActivities = (await familyRef.collection("activities").where("action", "==", ".subscriptionSubscribed").get()).size;
  result = await callable("subscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: updatedAt });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  subscription = await read(subscriptionRef);
  assert.equal(subscription.revision, revision);
  const afterActivities = (await familyRef.collection("activities").where("action", "==", ".subscriptionSubscribed").get()).size;
  assert.equal(afterActivities, beforeActivities);
  result = await callable("unsubscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  const firstUnsubscribeReceipt = result.body.data;
  assert.equal(firstUnsubscribeReceipt.updatedAt, firstUnsubscribeReceipt.acknowledgedAt);
  assert.equal(typeof firstUnsubscribeReceipt.updatedAt, "string");
  subscription = await read(subscriptionRef);
  assert.equal(subscription.active, false);
  result = await callable("unsubscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  assert.equal(result.body.data.updatedAt, firstUnsubscribeReceipt.updatedAt);
  assert.equal(result.body.data.acknowledgedAt, firstUnsubscribeReceipt.acknowledgedAt);
  const unsubscribeActivity = await read(familyRef.collection("activities").doc(
    `subscriptionUnsubscribed-${subscriptionRef.id}-${subscription.revision}`,
  ));
  assert.equal(unsubscribeActivity.action, ".subscriptionUnsubscribed");
  assert.equal(unsubscribeActivity.subscription_id, subscriptionRef.id);
  assert.equal(unsubscribeActivity.revision, subscription.revision);
  assert.equal(iso(unsubscribeActivity.updated_at), firstUnsubscribeReceipt.updatedAt);
  assert.equal(iso(unsubscribeActivity.acknowledged_at), firstUnsubscribeReceipt.acknowledgedAt);
  assert.equal((await read(subscriptionRef)).revision, subscription.revision);
  result = await callable("resubscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  subscription = await read(subscriptionRef);
  assert.equal(subscription.active, true);
  assert.equal(subscription.anchor_ref.owner_member_id, parentId);
  const generatedTodo = await read(familyRef.collection("todos").doc(`${guideId}__${parentId}__item-1`));
  assert.equal(generatedTodo.guide_version, guide.version);
  assert.equal(generatedTodo.subject_kind, "member");
  assert.equal(generatedTodo.source_guide_id, guideId);
  assert.equal(generatedTodo.updated_by, parentId);
  assert.equal("created_by" in generatedTodo, false);
  assert.equal("guide_hash" in generatedTodo, false);
});
test("unsubscribe replay fails closed for missing and malformed deterministic Activity receipts", async () => {
  const { user, familyRef, parentId } = await fixture("guide-replay-receipt");
  const guideId = id("guide-replay-receipt-guide");
  await seedGuide(guideId, [guideItem("item-1")]);
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(`${guideId}__${parentId}`);
  let result = await callable("subscribeGuide", user.idToken, {
    guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: null,
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  let subscription = await read(subscriptionRef);
  result = await callable("unsubscribeGuide", user.idToken, {
    guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at),
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  subscription = await read(subscriptionRef);
  const missingActivityRef = familyRef.collection("activities").doc(
    `subscriptionUnsubscribed-${subscriptionRef.id}-${subscription.revision}`,
  );
  await missingActivityRef.delete();
  await expectError("unsubscribeGuide", user.idToken, {
    guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at),
  }, "INVALID_ARGUMENT");

  result = await callable("resubscribeGuide", user.idToken, {
    guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at),
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  subscription = await read(subscriptionRef);
  result = await callable("unsubscribeGuide", user.idToken, {
    guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at),
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  subscription = await read(subscriptionRef);
  const malformedActivityRef = familyRef.collection("activities").doc(
    `subscriptionUnsubscribed-${subscriptionRef.id}-${subscription.revision}`,
  );
  await malformedActivityRef.update({
    action: ".subscriptionSubscribed",
    acknowledged_at: null,
    updated_at: null,
  });
  await expectError("unsubscribeGuide", user.idToken, {
    guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso(subscription.updated_at),
  }, "INVALID_ARGUMENT");
});

test("incomplete Guide generation rejects and does not create a subscription pointer", async () => {
  const { user, familyRef, parentId } = await fixture("incomplete-guide");
  const guideId = id("incomplete");
  await seedGuide(guideId, [guideItem("item-1")], { generation_complete: false });
  const result = await callable("subscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: null });
  assert.notEqual(result.response.ok, true, JSON.stringify(result.body));
  assert.equal(await read(familyRef.collection("guideSubscriptions").doc(`${guideId}__${parentId}`)), null);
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

test("Guide generation over 500 targets chunks under 400 writes and replay markers are idempotent", async () => {
  const { user, familyId, familyRef, parentId } = await fixture("chunks");
  const guideId = id("large-guide");
  const items = Array.from({ length: 501 }, (_, index) => guideItem(`item-${index}`, (index % 12) + 1));
  await seedGuide(guideId, items);
  const result = await callable("subscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: null });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  const operations = await familyRef.collection("lifecycleOperations").where("type", "==", "guide-subscribe").get();
  assert.equal(operations.size, 1);
  const operation = operations.docs[0].data();
  const targetRows = await familyRef.collection("lifecycleOperationTargets").doc(operation.operationId).collection("items").get();
  const markers = await familyRef.collection("lifecycleMarkers").where("operation_id", "==", operation.operationId).get();
  assert.equal(operation.targetCount, 502);
  assert.equal(operation.completed_count, 502);
  assert.equal(targetRows.size, 502);
  assert.equal(markers.size, 502);
  assert.equal(operation.counters.markers, 502);
  assert.ok(operation.counters.writes >= 502 * 2);
  assert.ok(operation.counters.writes <= 4 * 500);
  assert.ok(operation.finalizedAt);
  const finalizedActivities = await familyRef.collection("activities").where("action", "==", ".subscriptionSubscribed").get();
  assert.equal(finalizedActivities.size, 1);
  assert.equal(finalizedActivities.docs[0].data().target_todo_ids.length, items.length);
  assert.ok(markers.docs.every((marker) => marker.data().effect_writes <= 2));
  const representative = await read(familyRef.collection("todos").doc(`${guideId}__${parentId}__item-0`));
  for (const field of ["guide_id", "subscription_id", "source_guide_id", "source_guide_item_id", "subject_member_id",
    "status", "title", "window_start", "window_end", "schedule_rule", "shift_intent", "created_at", "updated_at"]) {
    assert.ok(field in representative, `missing generated Todo field ${field}`);
  }
  assert.equal(representative.pending_generation, null);
  const transitioned = await callable("transitionTodoStatus", user.idToken, {
    todoId: `${guideId}__${parentId}__item-0`, targetStatus: "done", expectedUpdatedAt: iso(representative.updated_at),
  });
  assert.equal(transitioned.response.ok, true, JSON.stringify(transitioned.body));
  assert.equal((await read(familyRef.collection("todos").doc(`${guideId}__${parentId}__item-0`))).status, "done");
  const beforeActivities = (await familyRef.collection("activities").where("action", "==", ".subscriptionSubscribed").get()).size;
  const replay = await callable("resubscribeGuide", user.idToken, { guideId, subjectMemberId: parentId, expectedSubscriptionUpdatedAt: iso((await read(familyRef.collection("guideSubscriptions").doc(`${guideId}__${parentId}`))).updated_at) });
  assert.equal(replay.response.ok, true, JSON.stringify(replay.body));
  const afterActivities = (await familyRef.collection("activities").where("action", "==", ".subscriptionSubscribed").get()).size;
  assert.equal(afterActivities, beforeActivities);
  assert.equal(familyId.startsWith("chunks-family-"), true);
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

test("explicit default database callable is accepted by the emulator harness", async () => {
  const { user, familyRef } = await fixture("default-db");
  const todoId = id("default-todo");
  const todo = await seedTodo(familyRef, todoId);
  const result = await callable("commitChainShift", user.idToken, {
    databaseId: "(default)", targetTodoId: todoId,
    chainIntent: { kind: "pinned", window_start: "2026-07-02", window_end: "2026-07-02" },
    expectedUpdatedAtByTodoId: { [todoId]: iso(todo.updated_at) },
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
});
