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
  claimLifecycleOperationChunk,
} = require("../src/firestore-adapter");
const { guideUpdatedHandler } = require("../src/guide-upgrade-trigger");
const { assertEmulatorEnforcesRules } = require("./emulator-rules-probe");
const { earliestCivilToday } = require("../src/lifecycle-shift");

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
    "Run npm run test:emulator, which starts Rules-enforcing emulators and sets them.",
  );
}
const runId = crypto.randomUUID();
const cleanupApp = admin.initializeApp({ projectId: PROJECT_ID });
const app = admin.initializeApp({ projectId: PROJECT_ID }, `dmv2-${runId}`);
const db = getFirestore(app);
require("./support/todo-creator-scan").installTodoCreatorScan(test, () => db);
const auth = admin.auth(app);
const callableBase = `http://${FUNCTIONS_HOST}/${PROJECT_ID}/us-central1`;
const firestoreRestBase = `http://${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const id = (label) => `${label}-${runId}`;
test.before(() => assertEmulatorEnforcesRules({ firestoreHost: FIRESTORE_HOST, projectId: PROJECT_ID, databaseId: "(default)" }));
const timestamp = () => Timestamp.fromDate(new Date());
const iso = (value) => (value?.toDate ? value.toDate().toISOString() : new Date(value).toISOString());
// Shift callables refuse windows that end before today, so shifted dates sit in next calendar year.
const FUTURE_YEAR = new Date().getUTCFullYear() + 1;
const futureDate = (monthDay) => `${FUTURE_YEAR}-${monthDay}`;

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
    birth_date: Timestamp.fromDate(new Date("1985-01-01T00:00:00Z")), birth_civil_date: "1985-01-01",
    archived_at: null, deleted_at: null,
    created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef.collection("members").doc(childId), {
    name: "Child", role: "child", user_id: null, birth_date: Timestamp.fromDate(new Date("2018-01-01T00:00:00Z")),
    birth_civil_date: "2018-01-01",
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
  await batch.commit();
  return { user, familyId, familyRef, parentId, childId };
}

async function seedTodo(familyRef, todoId, overrides = {}) {
  const value = {
    title: todoId, status: "pending", subject_member_id: "parent", member_id: "parent", subscription_id: null,
    window_start: futureDate("07-01"), window_end: futureDate("07-01"), precision: "day", schedule_rule: null,
    shift_intent: { kind: "pinned", window_start: futureDate("07-01"), window_end: futureDate("07-01") },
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
async function clientPatch(path, token, value) {
  return fetch(`${firestoreRestBase}/${path}`, {
    method: "PATCH", headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify(encodeFields(value)),
  });
}
async function waitFor(predicate, timeoutMs = 300000) {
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
  await expectError("commitChainShift", user.idToken, { operationId: id("outside-op"), targetTodoId: id("outside"), mode: "soloPinned", chainIntent: { kind: "pinned", window_start: futureDate("07-02"), window_end: futureDate("07-02") }, expectedUpdatedAtByTodoId: { [id("outside")]: iso(seeded.updated_at) } }, "FAILED_PRECONDITION");
  await expectError("commitChainShift", user.idToken, { operationId: id("pinned-chain-op"), targetTodoId: todoId, chainIntent: { kind: "pinned", window_start: futureDate("07-02"), window_end: futureDate("07-02") }, expectedUpdatedAtByTodoId: { [todoId]: iso(seeded.updated_at) } }, "INVALID_ARGUMENT");
  await expectError("commitChainShift", user.idToken, { operationId: id("stale-op"), targetTodoId: todoId, mode: "soloPinned", chainIntent: { kind: "pinned", window_start: futureDate("07-02"), window_end: futureDate("07-02") }, expectedUpdatedAtByTodoId: { [todoId]: new Date(0).toISOString() } }, "FAILED_PRECONDITION");
  assert.deepEqual(await read(ref), before);
  assert.equal(seeded.status, "pending");
});

test("authenticated chain shift persists canonical dates and writes no Activity", async () => {
  const { user, familyRef } = await fixture("chain");
  const todoId = id("chain-todo");
  const seeded = await seedTodo(familyRef, todoId, { subscription_id: id("sub") });
  const result = await callable("commitChainShift", user.idToken, {
    operationId: id("chain-op"),
    targetTodoId: todoId, mode: "soloPinned", chainIntent: { kind: "pinned", window_start: futureDate("07-02"), window_end: futureDate("07-02") },
    expectedUpdatedAtByTodoId: { [todoId]: iso(seeded.updated_at) },
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  const changed = await read(familyRef.collection("todos").doc(todoId));
  assert.equal(changed.window_start, futureDate("07-02"));
  assert.equal(changed.window_end, futureDate("07-02"));
  assert.equal(changed.shift_intent.start, futureDate("07-02"));
  assert.equal(changed.shift_intent.end, futureDate("07-02"));
  assert.equal((await familyRef.collection("activities").get()).empty, true);
  assert.equal((await familyRef.collection("operations").get()).empty, true);
});

test("E1b direct client schedule writes are denied and authoritative Todo is unchanged", async () => {
  const { user, familyId, familyRef } = await fixture("direct-deny");
  const todoId = id("direct-todo");
  const seeded = await seedTodo(familyRef, todoId);
  const baseline = await read(familyRef.collection("todos").doc(todoId));
  for (const mutation of [
    { window_start: futureDate("07-02"), window_end: futureDate("07-02") },
    { windowStart: futureDate("07-02") },
    { schedule_rule: { calendar: "gregorian", month: 2, day: 2 } },
    { shift_intent: { kind: "relativeOffset", offset: { day: 1 } } },
  ]) {
    const response = await clientPatch(`family/${familyId}/todos/${todoId}`, user.idToken, mutation);
    assert.equal(response.status, 403);
  }
  assert.deepEqual(await read(familyRef.collection("todos").doc(todoId)), baseline);
  assert.equal(seeded.status, "pending");
});

test("archive, restore, and hard-delete prove state", async () => {
  const { user, familyRef, parentId } = await fixture("lifecycle");
  const todoId = id("lifecycle-todo");
  let todo = await seedTodo(familyRef, todoId, {
    status: "done", completed_at: new Date("2026-07-02T00:00:00.000Z"), completed_by: parentId,
  });
  todo = await read(familyRef.collection("todos").doc(todoId));
  const completedAt = iso(todo.completed_at);
  let result = await callable("archiveTodo", user.idToken, { operationId: id("archive-op"), todoId, expectedUpdatedAt: iso(todo.updated_at) });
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
  assert.equal((await familyRef.collection("activities").get()).empty, true);

  const expiringId = id("expired");
  todo = await seedTodo(familyRef, expiringId, { status: "archived", previous_status: "pending", pending_purge_at: new Date(Date.now() - 1000), updated_at: timestamp() });
  result = await callable("hardDeleteExpiredTodo", user.idToken, { operationId: id("delete-op"), todoId: expiringId, expectedUpdatedAt: iso(todo.updated_at) });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
  assert.equal(await read(familyRef.collection("todos").doc(expiringId)), null);
});
test("anchor recalculation resumes 501 targets and emits one terminal summary", async () => {
  const { familyId, familyRef, childId } = await fixture("anchor-recalc");
  const memberRef = familyRef.collection("members").doc(childId);
  const beforeMember = (await memberRef.get()).data();
  const afterMember = {
    ...beforeMember,
    birth_date: Timestamp.fromDate(new Date("2019-01-01T00:00:00Z")),
    birth_civil_date: "2019-01-01",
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
  assert.equal((await familyRef.collection("activities").get()).empty, true);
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
    schedule_rule: { calendar: "gregorian", distance: { year: 60, day: order }, windowDuration: { day: 1 } },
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

test("F4 resume (review 2026-11-25): a resumed upgrade that re-adds an item over its system-archived Todo makes that Todo pending again", async () => {
  const { familyRef, parentId } = await fixture("guide-readd-resume");
  const guideId = id("guide-readd-resume");
  const subscriptionId = `${guideId}__${parentId}`;
  const anchorRef = { member_id: parentId, owner_member_id: parentId, kind: "birth_date" };
  await familyRef.collection("guideSubscriptions").doc(subscriptionId).set({
    guide_id: guideId, subject_member_id: parentId, guide_version: 1, guide_hash: "v1",
    anchor_ref: anchorRef, active: true, updated_at: timestamp(),
  });
  const item = (itemId, order) => ({
    id: itemId, title: itemId, sort_order: order, task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { year: 60, day: order }, windowDuration: { day: 1 } },
  });
  const todoRef = (itemId) => familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, itemId));
  for (const [order, itemId] of ["A", "B"].entries()) {
    await seedTodo(familyRef, todoRef(itemId).id, {
      guide_id: guideId, subscription_id: subscriptionId, source_guide_item_id: itemId, subject_member_id: parentId,
      anchor_ref: anchorRef, schedule_rule: item(itemId, order + 1).schedule_rule, shift_intent: { kind: "none" }, guide_version: 1,
    });
  }
  const upgrade = (hash, items, version, at) => applyCriticalGuideUpgrade(
    DATABASE_ID, guideId, { hash, items }, version, new Date(at), { familyId: familyRef.id },
  );
  await upgrade("v2", [item("A", 1)], 2, "2026-08-06T12:00:00Z");
  assert.equal((await read(todoRef("B"))).status, "archived");

  await interruptAfterStaging(() => upgrade("v3", [item("A", 1), item("B", 2)], 3, "2026-08-06T12:01:00Z"));
  const resumed = await upgrade("v3", [item("A", 1), item("B", 2)], 3, "2026-08-06T12:02:00Z");
  assert.deepEqual(resumed.results.map((row) => row.state), ["completed"], JSON.stringify(resumed));
  const reintroduced = await read(todoRef("B"));
  assert.equal(reintroduced.status, "pending");
  assert.equal(reintroduced.archived_at, null);
  assert.equal(reintroduced.subscription_id, subscriptionId);
  assert.equal(reintroduced.guide_version, 3);
  assert.equal(reintroduced.pending_generation, null);
});

test("guideUpdatedHandler applies exactly one critical version increase", async () => {
  const { familyRef, childId } = await fixture("guide-trigger");
  const guideId = id("guide-trigger");
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  await subscriptionRef.set({
    guide_id: guideId,
    subject_kind: "member",
    subject_member_id: childId,
    guide_version: 1,
    guide_hash: "v1",
    subscribed_at: timestamp(),
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    active: true,
    unsubscribed_at: null,
    revision: 1,
    updated_at: timestamp(),
  });
  const items = [{
    id: "A",
    title: "Trigger A",
    sort_order: 1,
    task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { year: 30, day: 7 }, windowDuration: { day: 1 } },
  }];
  const handler = guideUpdatedHandler(DATABASE_ID);
  const event = (before, after) => ({
    data: { before: { data: () => before }, after: { data: () => after } },
    params: { guideId },
  });
  const version = async () => (await subscriptionRef.get()).data().guide_version;

  const nonCritical = await handler(event({ version: 1 }, { version: 2, update_policy: "normal", hash: "v2", items }));
  assert.equal(nonCritical.skipped, true);
  assert.equal(await version(), 1);

  const equal = await handler(event({ version: 2 }, { version: 2, update_policy: "critical", hash: "v2", items }));
  assert.equal(equal.skipped, true);
  assert.equal(await version(), 1);

  const decreased = await handler(event({ version: 3 }, { version: 2, update_policy: "critical", hash: "v2", items }));
  assert.equal(decreased.skipped, true);
  assert.equal(await version(), 1);
  assert.equal((await familyRef.collection("todos").where("subscription_id", "==", subscriptionId).get()).size, 0);

  const applied = await handler(event(
    { guide_version: 1 },
    { guide_version: 2, update_policy: "critical", hash: "v2", items },
  ));
  assert.equal(applied.ok, true);
  assert.equal(applied.results.length, 1);
  assert.equal(await version(), 2);
  const todos = await familyRef.collection("todos").where("subscription_id", "==", subscriptionId).get();
  assert.equal(todos.size, 1);
  assert.equal(todos.docs[0].data().guide_version, 2);

  const replay = await handler(event({ guide_version: 1 }, { guide_version: 2, update_policy: "critical", hash: "v2", items }));
  assert.equal(replay.results.length, 0);
  assert.equal((await familyRef.collection("todos").where("subscription_id", "==", subscriptionId).get()).size, 1);
});
test("upgradeGuide receipt replays before stale subscription OCC; an unsubscribeGuide retry after success is acknowledged and changes nothing", async () => {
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
    expectedSubscriptionUpdatedAt: iso(initialUpdatedAt), today: iso(initialUpdatedAt).slice(0, 10),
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
  const beforeUnsubscribe = await read(subscriptionRef);
  const staleUnsubscribe = await callable("unsubscribeGuide", user.idToken, {
    ...unsubscribePayload,
    operationId: id("guide-callable-stale-unsubscribe"),
    expectedSubscriptionUpdatedAt: "2000-01-01T00:00:00.000Z",
  });
  assert.equal(staleUnsubscribe.body.error?.message, "stale_subscription_updated_at", JSON.stringify(staleUnsubscribe.body));
  assert.deepEqual(await read(subscriptionRef), beforeUnsubscribe);
  const unsubscribed = await callable("unsubscribeGuide", user.idToken, unsubscribePayload);
  assert.equal(unsubscribed.response.ok, true, JSON.stringify(unsubscribed.body));
  const afterUnsubscribe = await read(subscriptionRef);
  const unsubscribeRetry = await callable("unsubscribeGuide", user.idToken, unsubscribePayload);
  assert.equal(unsubscribeRetry.response.ok, true, JSON.stringify(unsubscribeRetry.body));
  assert.equal(unsubscribeRetry.body.data.idempotent, true);
  assert.equal(unsubscribeRetry.body.data.unsubscribed, true);
  assert.equal(unsubscribeRetry.body.data.revision, unsubscribed.body.data.revision);
  assert.equal(unsubscribeRetry.body.data.updatedAt, unsubscribed.body.data.updatedAt);
  assert.deepEqual(await read(subscriptionRef), afterUnsubscribe);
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
  assert.equal((await familyRef.collection("activities").get()).empty, true);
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
  assert.equal((await familyRef.collection("activities").get()).empty, true);
  assert.equal(familyId.startsWith("cascade-family-"), true);
});

test("non-first chain shift uses chronological scope, preserves predecessor, and writes no receipt", async () => {
  const { user, familyRef, parentId } = await fixture("chain-order");
  const subscriptionId = id("ordered-sub");
  await familyRef.collection("guideSubscriptions").doc(subscriptionId).set({
    guide_id: id("ordered-guide"), subject_member_id: parentId, active: true, revision: 1, updated_at: timestamp(),
  });
  const predecessorId = id("predecessor");
  const targetId = id("target");
  const laterId = id("later");
  await seedTodo(familyRef, predecessorId, {
    subscription_id: subscriptionId, window_start: futureDate("07-01"), window_end: futureDate("07-01"), sort_order: 10, shift_intent: { kind: "none" },
  });
  const target = await seedTodo(familyRef, targetId, {
    subscription_id: subscriptionId, window_start: futureDate("07-08"), window_end: futureDate("07-08"), sort_order: 20, shift_intent: { kind: "none" },
  });
  const later = await seedTodo(familyRef, laterId, {
    subscription_id: subscriptionId, window_start: futureDate("07-15"), window_end: futureDate("07-15"), sort_order: 30, shift_intent: { kind: "none" },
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
  assert.equal(predecessorAfter.window_start, futureDate("07-01"));
  assert.equal(targetAfter.window_start, futureDate("07-15"));
  assert.equal(targetAfter.window_end, futureDate("07-15"));
  assert.deepEqual(targetAfter.shift_intent, intent);
  assert.deepEqual(targetAfter.anchor_offset, intent.offset);
  assert.equal(laterAfter.window_start, futureDate("07-22"));
  assert.equal(laterAfter.window_end, futureDate("07-22"));
  assert.deepEqual(laterAfter.shift_intent, intent);
  assert.deepEqual(laterAfter.anchor_offset, intent.offset);
  assert.deepEqual(first.body.data.updatedTodos.map((todo) => todo.id).sort(), [laterId, targetId].sort());
  assert.equal((await familyRef.collection("activities").get()).empty, true);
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
  const restoreReplay = await callable("restoreMember", cascade.user.idToken, {
    memberId: cascade.childId, restoreTodos: true, expectedMemberRevision: 2,
  });
  assert.equal(restoreReplay.response.ok, true, JSON.stringify(restoreReplay.body));
  assert.equal(restoreReplay.body.data.replayed, true);
  assert.equal((await cascade.familyRef.collection("activities").get()).empty, true);
});

test("Q-07 restoreTodo and the restoreMember cascade recompute a pending Guide Todo from the current birth date", async () => {
  const { user, familyRef, childId } = await fixture("restore-recompute");
  const guideTodo = (overrides) => ({
    subject_member_id: childId, member_id: childId, guide_id: id("restore-guide"), subscription_id: id("restore-sub"),
    anchor_ref: { owner_member_id: childId, kind: "birth_date" },
    schedule_rule: { calendar: "gregorian", distance: { month: 2 }, windowDuration: { day: 14 } },
    shift_intent: { kind: "none" }, precision: "period",
    // The window an older birth date (2017-12-01) produced; the child's birth_civil_date is now 2018-01-01.
    window_start: "2018-02-01", window_end: "2018-02-14",
    status: "archived", previous_status: "pending", archived_at: timestamp(), pending_purge_at: timestamp(),
    ...overrides,
  });
  const restore = async (todoId) => {
    const before = await read(familyRef.collection("todos").doc(todoId));
    const result = await callable("restoreTodo", user.idToken, {
      operationId: id(`${todoId}-op`), todoId, expectedUpdatedAt: iso(before.updated_at),
    });
    assert.equal(result.response.ok, true, JSON.stringify(result.body));
    return read(familyRef.collection("todos").doc(todoId));
  };
  const plainId = id("restore-plain");
  await seedTodo(familyRef, plainId, guideTodo());
  let todo = await restore(plainId);
  assert.deepEqual([todo.status, todo.window_start, todo.window_end], ["pending", "2018-03-01", "2018-03-14"]);

  const offsetId = id("restore-offset");
  await seedTodo(familyRef, offsetId, guideTodo({
    shift_intent: { kind: "relativeOffset", offset: { day: 3 } }, window_start: "2018-02-04", window_end: "2018-02-17",
  }));
  todo = await restore(offsetId);
  assert.deepEqual([todo.window_start, todo.window_end], ["2018-03-04", "2018-03-17"]);
  assert.deepEqual(todo.shift_intent, { kind: "relativeOffset", offset: { day: 3 } });

  const doneId = id("restore-done");
  await seedTodo(familyRef, doneId, guideTodo({ previous_status: "done" }));
  todo = await restore(doneId);
  assert.deepEqual([todo.status, todo.window_start, todo.window_end], ["done", "2018-02-01", "2018-02-14"]);

  const pinnedId = id("restore-pinned");
  await seedTodo(familyRef, pinnedId, guideTodo({
    shift_intent: { kind: "pinned", start: "2018-02-01", end: "2018-02-14", precision: "period" },
  }));
  todo = await restore(pinnedId);
  assert.deepEqual([todo.status, todo.window_start, todo.window_end], ["pending", "2018-02-01", "2018-02-14"]);

  const memberRef = familyRef.collection("members").doc(childId);
  await memberRef.update({ archived_at: timestamp(), archived_by: "test", revision: 7 });
  const cascadedId = id("restore-cascaded");
  await seedTodo(familyRef, cascadedId, guideTodo({
    pending_purge_at: null, member_archive_provenance: { member_id: childId, operation_id: id("archive") },
  }));
  const cascade = await callable("restoreMember", user.idToken, {
    memberId: childId, restoreTodos: true, expectedMemberRevision: 7,
  });
  assert.equal(cascade.response.ok, true, JSON.stringify(cascade.body));
  todo = await read(familyRef.collection("todos").doc(cascadedId));
  assert.deepEqual([todo.status, todo.window_start, todo.window_end], ["pending", "2018-03-01", "2018-03-14"]);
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
    mode: "soloPinned", chainIntent: { kind: "pinned", window_start: futureDate("07-02"), window_end: futureDate("07-02") },
    expectedUpdatedAtByTodoId: { [todoId]: iso(todo.updated_at) },
  });
  assert.equal(result.response.ok, true, JSON.stringify(result.body));
});
test("ADR 0002: a Guide Todo whose anchor is not known yet shifts from its stored window; a conflict subscription is refused", async () => {
  const { user, familyRef } = await fixture("unknown-anchor");
  await familyRef.collection("members").doc("legacy-child").set({
    name: "Legacy", role: "child", user_id: null, birth_date: Timestamp.fromDate(new Date("2018-01-01T00:00:00Z")),
    archived_at: null, deleted_at: null, created_at: timestamp(), updated_at: timestamp(),
  });
  const conflictSubscriptionId = id("unknown-anchor-conflict-sub");
  await familyRef.collection("guideSubscriptions").doc(conflictSubscriptionId).set({
    guide_id: id("unknown-anchor-guide"), subject_member_id: "child", guide_version: 1,
    anchor_ref: { owner_member_id: "child", kind: "school_entry_date" },
    anchor: { kind: "school_entry_date", date: "2025-03-01" }, anchor_backfill: "conflict",
    started_at: timestamp(), unsubscribed_at: null,
  });
  const rule = { calendar: "gregorian", distance: { year: 7 }, windowDuration: { day: 14 } };
  const seedGuideTodo = (label, owner, kind, subscriptionId) => seedTodo(familyRef, id(`unknown-anchor-${label}`), {
    subject_member_id: owner, member_id: owner, guide_id: id("unknown-anchor-guide"), subscription_id: subscriptionId,
    anchor_ref: { owner_member_id: owner, kind }, schedule_rule: rule,
    window_start: futureDate("03-01"), window_end: futureDate("03-14"), precision: "week", shift_intent: { kind: "none" },
  });
  const shift = (label, todo) => callable("commitChainShift", user.idToken, {
    operationId: id(`unknown-anchor-${label}-op`), targetTodoId: id(`unknown-anchor-${label}`),
    chainIntent: { kind: "relativeOffset", offset: { month: 1 } },
    expectedUpdatedAtByTodoId: { [id(`unknown-anchor-${label}`)]: iso(todo.updated_at) },
  });

  for (const [label, owner, kind] of [
    ["school-entry", "child", "school_entry_date"],
    ["birth-date", "legacy-child", "birth_date"],
  ]) {
    const todo = await seedGuideTodo(label, owner, kind, id(`unknown-anchor-${label}-sub`));
    const result = await shift(label, todo);
    assert.equal(result.response.ok, true, `${label}: ${JSON.stringify(result.body)}`);
    const after = await read(familyRef.collection("todos").doc(id(`unknown-anchor-${label}`)));
    assert.deepEqual([after.window_start, after.window_end], [futureDate("04-01"), futureDate("04-14")], label);
    assert.deepEqual(after.shift_intent, { kind: "relativeOffset", offset: { year: 0, month: 1, week_of_year: 0, day: 0 } }, label);
  }

  const conflict = await seedGuideTodo("conflict", "child", "school_entry_date", conflictSubscriptionId);
  const refused = await shift("conflict", conflict);
  assert.equal(refused.response.ok, false, JSON.stringify(refused.body));
  const unchanged = await read(familyRef.collection("todos").doc(id("unknown-anchor-conflict")));
  assert.deepEqual([unchanged.window_start, unchanged.window_end], [futureDate("03-01"), futureDate("03-14")]);
});
test("anchor recovery partitions non-anchor fields, anchor sources, and terminal phase races", async () => {
  const { familyId, familyRef, childId } = await fixture("anchor-terminal-partition");
  const memberRef = familyRef.collection("members").doc(childId);
  const before = await read(memberRef);
  assert.equal((await recalculateMemberAnchors(
    DATABASE_ID, familyId, childId, before, { ...before, name: "Renamed", gender: "female" }, id("non-anchor"),
  )).state, "ignored");

  for (const [field, patch] of [
    ["is_born", { is_born: false }],
    ["anchors", { anchors: [{ kind: "due_date", member_id: childId, date: "2019-02-01" }] }],
  ]) {
    assert.equal((await recalculateMemberAnchors(
      DATABASE_ID, familyId, childId, before, { ...before, ...patch }, id(`anchor-ignored-${field}`),
    )).state, "ignored", field);
  }
  for (const [field, patch, kind] of [
    ["birth_date", {
      birth_date: Timestamp.fromDate(new Date("2019-01-01T12:00:00Z")), birth_civil_date: "2019-01-01",
    }, "birth_date"],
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
    assert.equal((await read(familyRef.collection("todos").doc(todoId))).window_start, "2019-01-02");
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
    const changed = {
      ...before, birth_date: Timestamp.fromDate(new Date("2019-03-01T12:00:00Z")), birth_civil_date: "2019-03-01",
    };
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
    assert.equal((await familyRef.collection("activities").get()).empty, true);
    if (terminalField === "missing") await memberRef.set(before);
    else await memberRef.set(before);
    setAnchorRecalculationHooks();
  }
});

test("guide staged insert interruption replays exact operation without duplicate Todo", async () => {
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
      schedule_rule: { calendar: "gregorian", distance: { year: 30, day: 1 } } }],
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
  assert.equal((await familyRef.collection("activities").get()).empty, true);
});

const NOW_BEFORE_2027_WINDOWS = new Date("2026-11-24T00:00:00Z");

async function interruptAfterStaging(run) {
  setAnchorRecalculationHooks({
    guideFinalizerPage: async () => { throw new Error("interrupt_after_staging"); },
  });
  try {
    await assert.rejects(run(), /interrupt_after_staging/);
  } finally {
    setAnchorRecalculationHooks();
  }
}

async function stageGuideF17(label, { viaTrigger = false } = {}) {
  const { user, familyRef, parentId, childId } = await fixture(label);
  const guideId = id(label);
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const updatedItem = {
    id: "f17-update", title: "Update v1", sort_order: 1, task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { day: 3300 }, windowDuration: { day: 7 } },
  };
  const addedItem = {
    id: "f17-add", title: "Added in v2", sort_order: 2, task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { day: 3400 }, windowDuration: { day: 7 } },
  };
  const updateTodoRef = familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, updatedItem.id));
  const addTodoRef = familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, addedItem.id));
  const subscribedAt = timestamp();
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, subject_kind: "member", guide_version: 1, guide_hash: "v1",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    active: true, unsubscribed_at: null, revision: 1, updated_at: subscribedAt,
  });
  await updateTodoRef.set({
    guide_id: guideId, subscription_id: subscriptionId, source_guide_item_id: updatedItem.id,
    subject_member_id: childId, subject_kind: "member",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    schedule_rule: updatedItem.schedule_rule, shift_intent: { kind: "none" }, status: "pending",
    title: updatedItem.title, window_start: "2027-01-12", window_end: "2027-01-18", guide_version: 1,
    created_at: subscribedAt, updated_at: subscribedAt,
  });
  const guide = {
    guide_id: guideId, active_version: 2, active_hash: "v2", hash: "v2",
    items: [{ ...updatedItem, title: "Update v2" }, addedItem],
  };
  await db.collection("guides").doc(guideId).set(guide);
  const resumePayload = {
    uid: user.uid, familyId: familyRef.id, actorMemberId: parentId, operationId: id(`${label}-upgrade`),
    guideId, subjectMemberId: childId, toVersion: 2, expectedSubscriptionUpdatedAt: subscribedAt,
  };

  await interruptAfterStaging(() => (viaTrigger
    ? applyCriticalGuideUpgrade(DATABASE_ID, guideId, guide, 2, NOW_BEFORE_2027_WINDOWS, { familyId: familyRef.id })
    : upgradeGuide(DATABASE_ID, resumePayload)));
  const stagedSubscription = await read(subscriptionRef);
  const stagedOperationId = stagedSubscription.pending_generation?.operation_id;
  assert.equal(typeof stagedOperationId, "string", JSON.stringify(stagedSubscription));
  assert.equal((await read(updateTodoRef)).pending_generation?.operation_id, stagedOperationId);
  assert.equal((await read(addTodoRef)).pending_generation?.status, "hidden");
  assert.equal((await read(addTodoRef)).status, undefined);

  const unsubscribePayload = {
    uid: user.uid, familyId: familyRef.id, actorMemberId: parentId, operationId: id(`${label}-unsubscribe`),
    guideId, subjectMemberId: childId, expectedSubscriptionUpdatedAt: stagedSubscription.updated_at,
  };
  await unsubscribeGuide(DATABASE_ID, unsubscribePayload);
  const operationRef = familyRef.collection("lifecycleOperations").doc(stagedOperationId);
  return {
    user, familyRef, guideId, guide, subscriptionRef, updateTodoRef, addTodoRef,
    resumePayload, unsubscribePayload, stagedOperationId, operationRef,
  };
}

async function reAddAsIosApplyGuideSubscription(subscriptionRef) {
  await subscriptionRef.update({ unsubscribed_at: null, active: true, updated_at: timestamp() });
  return read(subscriptionRef);
}

async function assertUpgradedToV2(f17) {
  const upgraded = await read(f17.subscriptionRef);
  assert.equal(upgraded.guide_version, 2);
  assert.equal(upgraded.pending_generation, null);
  assert.equal(typeof upgraded.active_generation?.operation_id, "string");
  assert.notEqual(upgraded.active_generation.operation_id, f17.stagedOperationId);
  assert.equal((await read(f17.operationRef)).state, "superseded");
  const update = await read(f17.updateTodoRef);
  assert.equal(update.pending_generation, null);
  assert.equal(update.title, "Update v2");
  assert.equal(update.generation_operation_id, upgraded.active_generation.operation_id);
  const add = await read(f17.addTodoRef);
  assert.equal(add.pending_generation, null);
  assert.equal(add.status, "pending");
  assert.equal(add.title, "Added in v2");
  assert.equal(add.generation_operation_id, upgraded.active_generation.operation_id);
  return upgraded;
}

test("F17 (#100): nothing staged outlives Unsubscribe, so the re-add shows v1 and a same-id retry upgrades through the successor operation", async () => {
  const f17 = await stageGuideF17("guide-f17");

  assert.equal((await read(f17.operationRef)).state, "superseded");
  const rolledBack = await read(f17.updateTodoRef);
  assert.equal(rolledBack.pending_generation, null);
  assert.equal(rolledBack.title, "Update v1");
  assert.equal(rolledBack.status, "pending");
  assert.equal(await read(f17.addTodoRef), null);

  const reAdded = await reAddAsIosApplyGuideSubscription(f17.subscriptionRef);
  assert.equal(reAdded.guide_version, 1);
  assert.equal(reAdded.pending_generation, null);
  assert.equal(reAdded.pending_upgrade_to, null);
  assert.equal((await read(f17.updateTodoRef)).pending_generation, null);

  const retried = await upgradeGuide(DATABASE_ID, { ...f17.resumePayload, expectedSubscriptionUpdatedAt: reAdded.updated_at });
  assert.equal(retried.results?.[0]?.state, "completed", JSON.stringify(retried));
  const upgraded = await assertUpgradedToV2(f17);
  assert.equal(retried.results[0].operationId, upgraded.active_generation.operation_id);

  const replay = await upgradeGuide(DATABASE_ID, { ...f17.resumePayload, expectedSubscriptionUpdatedAt: reAdded.updated_at });
  assert.equal(replay.idempotent, true);
  assert.equal(replay.operationId, upgraded.active_generation.operation_id);
});

test("F17 (#100): after the rollback and re-add, a new client operation id upgrades the subscription to v2", async () => {
  const f17 = await stageGuideF17("guide-f17-fresh");
  const reAdded = await reAddAsIosApplyGuideSubscription(f17.subscriptionRef);
  const fresh = await callable("upgradeGuide", f17.user.idToken, {
    operationId: id("guide-f17-fresh-call"),
    guideId: f17.guideId, subjectMemberId: f17.resumePayload.subjectMemberId, toVersion: 2,
    expectedSubscriptionUpdatedAt: iso(reAdded.updated_at), today: iso(reAdded.updated_at).slice(0, 10),
  });
  assert.equal(fresh.response.ok, true, JSON.stringify(fresh.body));
  await assertUpgradedToV2(f17);
});

test("F17 (#100): the trigger path takes the successor of the operation an Unsubscribe superseded", async () => {
  const f17 = await stageGuideF17("guide-f17-trigger", { viaTrigger: true });
  assert.equal((await read(f17.operationRef)).state, "superseded");
  assert.equal(await read(f17.addTodoRef), null);
  await reAddAsIosApplyGuideSubscription(f17.subscriptionRef);
  const result = await applyCriticalGuideUpgrade(DATABASE_ID, f17.guideId, f17.guide, 2, NOW_BEFORE_2027_WINDOWS, { familyId: f17.familyRef.id });
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  assert.notEqual(result.results[0].operationId, f17.stagedOperationId);
  await assertUpgradedToV2(f17);
});

test("F17 (#100): an Unsubscribe retry after a lost response is idempotent and leaves the rollback as it is", async () => {
  const f17 = await stageGuideF17("guide-f17-unsub-retry");
  const before = await read(f17.updateTodoRef);
  const retried = await unsubscribeGuide(DATABASE_ID, f17.unsubscribePayload);
  assert.equal(retried.idempotent, true);
  const after = await read(f17.updateTodoRef);
  assert.equal(after.pending_generation, null);
  assert.equal(iso(after.updated_at), iso(before.updated_at));
  assert.equal(await read(f17.addTodoRef), null);
  assert.equal((await read(f17.operationRef)).state, "superseded");
});

test("F17 (#100): a claim on a superseded upgrade operation stages nothing and keeps it superseded", async () => {
  const f17 = await stageGuideF17("guide-f17-claim");
  await f17.operationRef.update({ cursor: 0 });
  const before = (await f17.familyRef.collection("lifecycleMarkers").get()).size;
  const claim = await claimLifecycleOperationChunk(
    DATABASE_ID, f17.familyRef.id, f17.stagedOperationId, "guide-upgrade",
    async () => { throw new Error("f17_claim_ran_an_effect"); },
  );
  assert.equal(claim.state, "superseded");
  assert.equal(claim.writes, 0);
  assert.equal((await read(f17.operationRef)).state, "superseded");
  assert.equal((await f17.familyRef.collection("lifecycleMarkers").get()).size, before);
  assert.equal((await read(f17.subscriptionRef)).pending_generation, null);
  assert.equal(await read(f17.addTodoRef), null);
});

test("R1 (#101): a finalized upgrade leaves no stage of its own on a Todo it targeted, so a Todo completed mid-upgrade keeps its content and loses the stage", async () => {
  const { user, familyRef, parentId, childId } = await fixture("guide-r1");
  const guideId = id("guide-r1");
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const item = {
    id: "r1-update", title: "Update v1", sort_order: 1, task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { day: 3300 }, windowDuration: { day: 7 } },
  };
  const todoRef = familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, item.id));
  const subscribedAt = timestamp();
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, subject_kind: "member", guide_version: 1, guide_hash: "v1",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    active: true, unsubscribed_at: null, revision: 1, updated_at: subscribedAt,
  });
  await todoRef.set({
    guide_id: guideId, subscription_id: subscriptionId, source_guide_item_id: item.id,
    subject_member_id: childId, subject_kind: "member",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    schedule_rule: item.schedule_rule, shift_intent: { kind: "none" }, status: "pending",
    title: item.title, window_start: "2027-01-12", window_end: "2027-01-18", precision: "week", guide_version: 1,
    created_at: subscribedAt, updated_at: subscribedAt,
  });
  await db.collection("guides").doc(guideId).set({
    guide_id: guideId, active_version: 2, active_hash: "v2", hash: "v2",
    items: [{ ...item, title: "Update v2" }],
  });
  const payload = {
    uid: user.uid, familyId: familyRef.id, actorMemberId: parentId, operationId: id("guide-r1-upgrade"),
    guideId, subjectMemberId: childId, toVersion: 2, expectedSubscriptionUpdatedAt: subscribedAt,
  };

  await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, payload));
  const stagedOperationId = (await read(subscriptionRef)).pending_generation?.operation_id;
  assert.equal(typeof stagedOperationId, "string");
  assert.equal((await read(todoRef)).pending_generation?.operation_id, stagedOperationId);

  const completedAt = timestamp();
  await todoRef.update({ status: "done", completed_at: completedAt, completed_by: parentId, updated_at: completedAt });

  const finalizedAt = new Date(completedAt.toMillis() + 1000);
  await upgradeGuide(DATABASE_ID, payload, finalizedAt);
  const upgraded = await read(subscriptionRef);
  assert.equal(upgraded.guide_version, 2);
  assert.equal(upgraded.pending_generation, null);
  assert.equal(upgraded.active_generation?.operation_id, stagedOperationId);
  assert.equal((await read(familyRef.collection("lifecycleOperations").doc(stagedOperationId))).state, "completed");
  const completed = await read(todoRef);
  assert.equal(completed.status, "done");
  assert.equal(completed.title, "Update v1");
  assert.equal(completed.pending_generation, null);
  assert.equal(completed.window_start, "2027-01-12");
  assert.equal(completed.updated_at.toMillis(), finalizedAt.getTime());
});

test("#104: a done Todo stamped by an earlier upgrade keeps that stamp after the next upgrade, at a guide_version no newer than the active generation", async () => {
  const { familyRef, childId } = await fixture("guide-104");
  const guideId = id("guide-104");
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const item = (itemId, title, day) => ({
    id: itemId, title, sort_order: day, task_type: "deadline",
    schedule_rule: { calendar: "gregorian", distance: { day }, windowDuration: { day: 7 } },
  });
  const doneRef = familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, "done-104"));
  const pendingRef = familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, "pending-104"));
  const subscribedAt = timestamp();
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, subject_kind: "member", guide_version: 1, guide_hash: "v1",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    active: true, unsubscribed_at: null, revision: 1, updated_at: subscribedAt,
  });
  for (const [ref, itemId, day] of [[doneRef, "done-104", 3300], [pendingRef, "pending-104", 3400]]) {
    await ref.set({
      guide_id: guideId, subscription_id: subscriptionId, source_guide_item_id: itemId,
      subject_member_id: childId, subject_kind: "member",
      anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
      schedule_rule: item(itemId, itemId, day).schedule_rule, shift_intent: { kind: "none" }, status: "pending",
      title: `${itemId} v1`, window_start: "2027-01-01", window_end: "2027-01-07", precision: "week", guide_version: 1,
      created_at: subscribedAt, updated_at: subscribedAt,
    });
  }
  const guideAt = (version) => ({
    hash: `v${version}`,
    items: [item("done-104", `done-104 v${version}`, 3300), item("pending-104", `pending-104 v${version}`, 3400)],
  });

  const first = await applyCriticalGuideUpgrade(DATABASE_ID, guideId, guideAt(2), 2, NOW_BEFORE_2027_WINDOWS, { familyId: familyRef.id });
  assert.equal(first.results?.[0]?.state, "completed", JSON.stringify(first));
  const firstOperationId = first.results[0].operationId;
  assert.equal((await read(doneRef)).generation_operation_id, firstOperationId);
  const completedAt = timestamp();
  await doneRef.update({ status: "done", completed_at: completedAt, completed_by: childId, updated_at: completedAt });

  const second = await applyCriticalGuideUpgrade(DATABASE_ID, guideId, guideAt(3), 3, NOW_BEFORE_2027_WINDOWS, { familyId: familyRef.id });
  assert.equal(second.results?.[0]?.state, "completed", JSON.stringify(second));
  const active = (await read(subscriptionRef)).active_generation;
  assert.equal(active.operation_id, second.results[0].operationId);
  assert.equal(active.version, 3);
  assert.notEqual(active.operation_id, firstOperationId);

  const done = await read(doneRef);
  assert.equal(done.status, "done");
  assert.equal(done.title, "done-104 v2");
  assert.equal(done.pending_generation, null);
  assert.equal(done.generation_operation_id, firstOperationId);
  assert.ok(done.guide_version <= active.version, `done guide_version ${done.guide_version} is newer than active ${active.version}`);
  const pending = await read(pendingRef);
  assert.equal(pending.generation_operation_id, active.operation_id);
  assert.equal(pending.guide_version, active.version);
});

const civilDays = (from, to) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000);
const CHILD_BIRTH = "2018-01-01";

async function f16Fixture(label, items) {
  const { user, familyRef, parentId, childId } = await fixture(label);
  const guideId = id(label);
  const subscriptionId = `${guideId}__${childId}`;
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(subscriptionId);
  const subscribedAt = timestamp();
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, subject_kind: "member", guide_version: 1, guide_hash: "v1",
    anchor_ref: { member_id: childId, owner_member_id: childId, kind: "birth_date" },
    active: true, unsubscribed_at: null, revision: 1, updated_at: subscribedAt,
  });
  const guide = { guide_id: guideId, active_version: 2, active_hash: "v2", hash: "v2", items };
  await db.collection("guides").doc(guideId).set(guide);
  const todoRef = (itemId) => familyRef.collection("todos").doc(deterministicTodoId(subscriptionId, itemId));
  const payload = {
    uid: user.uid, familyId: familyRef.id, actorMemberId: parentId, operationId: id(`${label}-upgrade`),
    guideId, subjectMemberId: childId, toVersion: 2, expectedSubscriptionUpdatedAt: subscribedAt,
  };
  return { user, familyRef, guideId, guide, subscriptionRef, todoRef, payload };
}

const f16Item = (itemId, startDate, days) => ({
  id: itemId, title: itemId, sort_order: 1, task_type: "deadline",
  schedule_rule: { calendar: "gregorian", distance: { day: civilDays(CHILD_BIRTH, startDate) }, windowDuration: { day: days } },
});

test("F16: an upgrade never creates an item that has already ended, and still creates one that ends today", async () => {
  const now = new Date("2026-11-24T12:00:00Z");
  const f16 = await f16Fixture("guide-f16-ended", [
    f16Item("f16-ended", "2026-11-16", 7),
    f16Item("f16-ends-today", "2026-11-18", 7),
  ]);
  const result = await upgradeGuide(DATABASE_ID, f16.payload, now);
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  assert.equal(await read(f16.todoRef("f16-ended")), null);
  const endsToday = await read(f16.todoRef("f16-ends-today"));
  assert.equal(endsToday.status, "pending");
  assert.equal(endsToday.window_end, "2026-11-24");
});

test("F16: a resumed upgrade uses its own day, so it drops an add that ended in between and deletes its hidden staged document", async () => {
  const stagedOn = new Date("2026-10-01T12:00:00Z");
  const resumedOn = new Date("2026-11-24T12:00:00Z");
  const f16 = await f16Fixture("guide-f16-resume", [
    f16Item("f16-ends-between", "2026-10-10", 7),
    f16Item("f16-later", "2027-03-01", 7),
  ]);
  await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f16.payload, stagedOn));
  const staged = await read(f16.todoRef("f16-ends-between"));
  assert.equal(staged.status, undefined);
  assert.equal(staged.pending_generation?.status, "hidden");

  const result = await upgradeGuide(DATABASE_ID, f16.payload, resumedOn);
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  assert.equal(await read(f16.todoRef("f16-ends-between")), null);
  const later = await read(f16.todoRef("f16-later"));
  assert.equal(later.status, "pending");
  assert.equal(later.pending_generation, null);
  const subscription = await read(f16.subscriptionRef);
  assert.equal(subscription.guide_version, 2);
  assert.equal(subscription.pending_generation, null);
});

test("F16: a resume whose dropped add is already gone, with its claim not yet done, still completes", async () => {
  const stagedOn = new Date("2026-10-01T12:00:00Z");
  const resumedOn = new Date("2026-11-24T12:00:00Z");
  const f16 = await f16Fixture("guide-f16-gone", [
    f16Item("f16-ends-between", "2026-10-10", 7),
    f16Item("f16-later", "2027-03-01", 7),
  ]);
  await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f16.payload, stagedOn));
  const operationId = (await read(f16.subscriptionRef)).pending_generation.operation_id;
  const droppedRef = f16.todoRef("f16-ends-between");
  const markers = await f16.familyRef.collection("lifecycleMarkers")
    .where("operation_id", "==", operationId).where("target_id", "==", droppedRef.id).get();
  assert.equal(markers.size, 1);
  await markers.docs[0].ref.delete();
  await droppedRef.delete();
  await f16.familyRef.collection("lifecycleOperations").doc(operationId).update({ cursor: 0 });

  const result = await upgradeGuide(DATABASE_ID, f16.payload, resumedOn);
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  assert.equal(await read(droppedRef), null);
  assert.equal((await read(f16.todoRef("f16-later"))).status, "pending");
  assert.equal((await read(f16.subscriptionRef)).guide_version, 2);
});

test("F16 (Q-03): an upgrade judges ended on the app's civil today, so an item that ended yesterday in KST is not added at 08:00 KST", async () => {
  const at0800Kst = new Date("2026-11-24T23:00:00Z");
  const f16 = await f16Fixture("guide-f16-kst", [
    f16Item("f16-ended-yesterday-kst", "2026-11-18", 7),
    f16Item("f16-ends-today-kst", "2026-11-19", 7),
  ]);
  const result = await upgradeGuide(DATABASE_ID, { ...f16.payload, today: "2026-11-25" }, at0800Kst);
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  assert.equal(await read(f16.todoRef("f16-ended-yesterday-kst")), null);
  const endsToday = await read(f16.todoRef("f16-ends-today-kst"));
  assert.equal(endsToday.status, "pending");
  assert.equal(endsToday.window_end, "2026-11-25");
});

test("F16 (Q-03): the critical-upgrade trigger has no client day and keeps the earliest civil today", async () => {
  const at0800Kst = new Date("2026-11-24T23:00:00Z");
  const f16 = await f16Fixture("guide-f16-trigger-day", [
    f16Item("f16-ends-utc-minus-12-today", "2026-11-18", 7),
    f16Item("f16-ended-everywhere", "2026-11-17", 7),
  ]);
  const result = await applyCriticalGuideUpgrade(DATABASE_ID, f16.guideId, f16.guide, 2, at0800Kst, { familyId: f16.familyRef.id });
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  const endsToday = await read(f16.todoRef("f16-ends-utc-minus-12-today"));
  assert.equal(endsToday?.status, "pending", "an item still current at UTC-12 is added by the trigger");
  assert.equal(endsToday.window_end, "2026-11-24");
  assert.equal(await read(f16.todoRef("f16-ended-everywhere")), null);
});

test("Q-03 transition: an upgradeGuide call with no today, from an older app, judges ended on the earliest civil today (UTC-12)", async () => {
  const f16 = await f16Fixture("guide-f16-no-today", []);
  const serverDay = earliestCivilToday(f16.payload.expectedSubscriptionUpdatedAt.toDate());
  const startOf = (daysBack) => new Date(Date.parse(`${serverDay}T00:00:00Z`) - daysBack * 86400000).toISOString().slice(0, 10);
  await db.collection("guides").doc(f16.guideId).update({ items: [
    f16Item("f16-no-today-ended", startOf(7), 7),
    f16Item("f16-no-today-ends-today", startOf(6), 7),
  ] });
  const { uid, familyId, actorMemberId, ...data } = f16.payload;
  const upgraded = await callable("upgradeGuide", f16.user.idToken, {
    ...data, expectedSubscriptionUpdatedAt: iso(data.expectedSubscriptionUpdatedAt),
  });
  assert.equal(upgraded.response.ok, true, JSON.stringify(upgraded.body));
  assert.equal(await read(f16.todoRef("f16-no-today-ended")), null);
  const endsToday = await read(f16.todoRef("f16-no-today-ends-today"));
  assert.equal(endsToday?.status, "pending", "an item still current at UTC-12 is added");
  assert.equal(endsToday.window_end, serverDay);
});

const F4_V1_RULE = { calendar: "gregorian", distance: { day: 1 }, windowDuration: { day: 7 } };

async function f4Fixture(label, items, v1Todos) {
  const f16 = await f16Fixture(label, items);
  const subscription = await read(f16.subscriptionRef);
  for (const [itemId, window] of Object.entries(v1Todos)) {
    await f16.todoRef(itemId).set({
      guide_id: f16.guideId, subscription_id: f16.subscriptionRef.id, source_guide_item_id: itemId,
      subject_member_id: subscription.subject_member_id, subject_kind: "member", anchor_ref: subscription.anchor_ref,
      schedule_rule: F4_V1_RULE, shift_intent: { kind: "none" }, status: "pending", title: itemId,
      window_start: window[0], window_end: window[1], guide_version: 1, guide_hash: "v1",
      created_at: timestamp(), updated_at: timestamp(),
    });
  }
  return f16;
}

test("F4 (SR-026, §2.2): a Todo completed or pinned while an upgrade call runs keeps its window and rule, and a removed item completed meanwhile is not archived", async () => {
  const now = new Date("2026-11-24T12:00:00Z");
  const f4 = await f4Fixture("guide-f4-racing", [
    f16Item("f4-kept", "2030-03-01", 7),
    f16Item("f4-done", "2030-04-01", 7),
    f16Item("f4-pinned", "2030-05-01", 7),
  ], {
    "f4-kept": ["2029-03-01", "2029-03-07"],
    "f4-done": ["2029-04-01", "2029-04-07"],
    "f4-pinned": ["2029-05-01", "2029-05-07"],
    "f4-removed": ["2029-06-01", "2029-06-07"],
  });
  let raced = false;
  setAnchorRecalculationHooks({
    guideFinalizerPage: async () => {
      if (raced) return;
      raced = true;
      await f4.todoRef("f4-done").update({ status: "done", completed_at: timestamp() });
      await f4.todoRef("f4-pinned").update({ shift_intent: { kind: "pinned" } });
      await f4.todoRef("f4-removed").update({ status: "done", completed_at: timestamp() });
    },
  });
  let result;
  try {
    result = await upgradeGuide(DATABASE_ID, f4.payload, now);
  } finally {
    setAnchorRecalculationHooks();
  }
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  const kept = await read(f4.todoRef("f4-kept"));
  assert.deepEqual([kept.window_start, kept.window_end, kept.guide_version], ["2030-03-01", "2030-03-07", 2], "the upgrade ran");
  for (const [itemId, status, window] of [
    ["f4-done", "done", ["2029-04-01", "2029-04-07"]],
    ["f4-pinned", "pending", ["2029-05-01", "2029-05-07"]],
    ["f4-removed", "done", ["2029-06-01", "2029-06-07"]],
  ]) {
    const todo = await read(f4.todoRef(itemId));
    assert.equal(todo.status, status, itemId);
    assert.deepEqual([todo.window_start, todo.window_end], window, `${itemId} keeps its window`);
    assert.deepEqual(todo.schedule_rule, F4_V1_RULE, `${itemId} keeps its rule`);
    assert.equal(todo.guide_version, 1, itemId);
    assert.equal(todo.pending_generation, null, `${itemId} has no stage left`);
  }
  assert.equal((await read(f4.todoRef("f4-removed"))).subscription_id, f4.subscriptionRef.id);
  assert.equal((await read(f4.subscriptionRef)).guide_version, 2);
});

test("F4b (SR-026): a resume after a relative shift writes the v2 window under the Todo's current offset", async () => {
  const stagedOn = new Date("2026-11-24T12:00:00Z");
  const resumedOn = new Date("2026-11-24T13:00:00Z");
  const f4b = await f4Fixture("guide-f4b-resume", [f16Item("f4b-shifted", "2030-05-01", 7)], {
    "f4b-shifted": ["2029-05-01", "2029-05-07"],
  });
  await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f4b.payload, stagedOn));
  await f4b.todoRef("f4b-shifted").update({
    shift_intent: { kind: "relativeOffset", offset: { day: 1 } }, window_start: "2029-05-02", window_end: "2029-05-08",
  });
  const result = await upgradeGuide(DATABASE_ID, f4b.payload, resumedOn);
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  const shifted = await read(f4b.todoRef("f4b-shifted"));
  assert.deepEqual([shifted.window_start, shifted.window_end], ["2030-05-02", "2030-05-08"]);
  assert.deepEqual(shifted.shift_intent, { kind: "relativeOffset", offset: { day: 1 } });
  assert.equal(shifted.guide_version, 2);
  assert.equal(shifted.pending_generation, null);
});

const F10_ITEMS = [f16Item("f10-kept", "2030-03-01", 7), f16Item("f10-added", "2030-04-01", 7)];

async function f10Family(label, guideId, { unsubscribed }) {
  const { user, familyRef, parentId, childId } = await fixture(label);
  const subscriptionRef = familyRef.collection("guideSubscriptions").doc(`${guideId}__${childId}`);
  const anchorRef = { member_id: childId, owner_member_id: childId, kind: "birth_date" };
  await subscriptionRef.set({
    guide_id: guideId, subject_member_id: childId, subject_kind: "member", guide_version: 1, guide_hash: "v1",
    anchor_ref: anchorRef, active: true, unsubscribed_at: null, revision: 1, updated_at: timestamp(),
  });
  const todoRef = (itemId) => familyRef.collection("todos").doc(deterministicTodoId(subscriptionRef.id, itemId));
  await todoRef("f10-kept").set({
    guide_id: guideId, subscription_id: subscriptionRef.id, source_guide_item_id: "f10-kept",
    subject_member_id: childId, subject_kind: "member", anchor_ref: anchorRef,
    schedule_rule: F4_V1_RULE, shift_intent: { kind: "none" }, status: "pending", title: "f10-kept",
    window_start: "2029-03-01", window_end: "2029-03-07", guide_version: 1, guide_hash: "v1",
    created_at: timestamp(), updated_at: timestamp(),
  });
  if (unsubscribed) {
    await unsubscribeGuide(DATABASE_ID, {
      uid: user.uid, familyId: familyRef.id, actorMemberId: parentId, operationId: id(`${label}-unsubscribe`),
      guideId, subjectMemberId: childId,
    });
  }
  return { user, familyRef, childId, subscriptionRef, todoRef };
}

const f10Docs = async (family) => ({
  subscription: await read(family.subscriptionRef),
  kept: await read(family.todoRef("f10-kept")),
});

async function assertF10Untouched(family, guideId, before) {
  assert.deepEqual(await f10Docs(family), before);
  assert.equal(await read(family.todoRef("f10-added")), null);
  const operations = await family.familyRef.collection("lifecycleOperations")
    .where("type", "==", `guide-upgrade-${guideId}-2`).get();
  assert.equal(operations.size, 0);
}

test("F10 (GR-07, owner 2026-11-25): the critical-upgrade trigger skips an unsubscribed subscription, writes nothing to it, and still upgrades the families after it", async () => {
  const guideId = id("guide-f10-wide");
  const removed = await f10Family("guide-f10-wide-a", guideId, { unsubscribed: true });
  const kept = await f10Family("guide-f10-wide-b", guideId, { unsubscribed: false });
  // The family-wide query returns families in path order, so the unsubscribed one is processed first.
  assert.ok(removed.familyRef.id < kept.familyRef.id);
  const before = await f10Docs(removed);
  const guide = { guide_id: guideId, guide_version: 2, update_policy: "critical", hash: "v2", items: F10_ITEMS };
  const result = await guideUpdatedHandler(DATABASE_ID)({
    data: { before: { data: () => ({ guide_version: 1 }) }, after: { data: () => guide } },
    params: { guideId },
  });
  assert.deepEqual(result.results.map((row) => row.state), ["completed"], JSON.stringify(result));
  await assertF10Untouched(removed, guideId, before);
  assert.equal((await read(kept.subscriptionRef)).guide_version, 2);
  assert.equal((await read(kept.todoRef("f10-kept"))).window_start, "2030-03-01");
  assert.equal((await read(kept.todoRef("f10-added"))).status, "pending");
});

test("F10 (GR-07, owner 2026-11-25): an upgradeGuide call for an unsubscribed subscription succeeds with nothing to do and writes nothing", async () => {
  const guideId = id("guide-f10-call");
  await db.collection("guides").doc(guideId).set({
    guide_id: guideId, active_version: 2, active_hash: "v2", hash: "v2", items: F10_ITEMS,
  });
  const removed = await f10Family("guide-f10-call", guideId, { unsubscribed: true });
  const before = await f10Docs(removed);
  const call = await callable("upgradeGuide", removed.user.idToken, {
    operationId: id("guide-f10-call-upgrade"), guideId, subjectMemberId: removed.childId, toVersion: 2,
    expectedSubscriptionUpdatedAt: iso(before.subscription.updated_at), today: iso(before.subscription.updated_at).slice(0, 10),
  });
  assert.equal(call.response.ok, true, JSON.stringify(call.body));
  assert.deepEqual(call.body.data.results, []);
  await assertF10Untouched(removed, guideId, before);
});

// Round 4 (review r2, 2026-11-25): every case of a Guide upgrade's Todo step, one row each. A row is the Todo's state
// when the upgrade stages it, what changes before finalize (inside the call, or between an interrupted call and its
// resume), the item's kind in the target version, and whether a newer version supersedes the staged one. The owner
// rule of each row is in the report's case table (lane-guide-codetoday.md, Round 4).
const GT_STAGED = new Date("2026-11-24T12:00:00Z");
const GT_RESUMED = new Date("2026-11-24T13:00:00Z");
const GT_KEEP_START = "2030-03-01";
const GT_V3_START = "2030-06-01";
const gtItem = (start) => f16Item("t", start, 7);
const gtOther = f16Item("other", "2030-04-01", 7);
const GT_FAR = () => Timestamp.fromDate(new Date("2027-01-01T00:00:00Z"));

// As member-cascade.js archives a member's pending Todo.
const GT_CASCADE = () => ({
  status: "archived", previous_status: "pending", archived_by: "system", archived_at: timestamp(), pending_purge_at: GT_FAR(),
  member_archive_provenance: { member_id: "child", operation_id: "member-archive-op" },
});

const GT_MUTATIONS = {
  done: (ref) => ref.update({ status: "done", completed_at: timestamp(), completed_by: "parent" }),
  skipped: (ref) => ref.update({ status: "skipped" }),
  pinned: (ref) => ref.update({ shift_intent: { kind: "pinned" } }),
  shifted: (ref) => ref.update({
    shift_intent: { kind: "relativeOffset", offset: { day: 1 } }, window_start: "2029-03-02", window_end: "2029-03-08",
  }),
  parentArchived: (ref) => ref.update({
    status: "archived", previous_status: "pending", archived_by: "parent", archived_at: timestamp(), pending_purge_at: GT_FAR(),
  }),
  deleted: (ref) => ref.delete(),
  restored: (ref) => ref.update({ status: "pending", previous_status: null, pending_purge_at: null }),
  cascadeArchived: (ref) => ref.update(GT_CASCADE()),
  restoredThenCascadeArchived: async (ref) => {
    await ref.update({ status: "pending", previous_status: null, pending_purge_at: null });
    await ref.update(GT_CASCADE());
  },
  restoredThenDone: async (ref) => {
    await ref.update({ status: "pending", previous_status: null, pending_purge_at: null });
    await ref.update({ status: "done", completed_at: timestamp(), completed_by: "parent" });
  },
  restoredThenParentArchived: async (ref) => {
    await ref.update({ status: "pending", previous_status: null, pending_purge_at: null });
    await ref.update({
      status: "archived", previous_status: "pending", archived_by: "parent", archived_at: timestamp(), pending_purge_at: GT_FAR(),
    });
  },
};

async function gtSeed(f, seed) {
  if (seed === "none") return;
  const subscription = await read(f.subscriptionRef);
  const common = {
    guide_id: f.guideId, source_guide_item_id: "t", subject_member_id: subscription.subject_member_id,
    subject_kind: "member", anchor_ref: subscription.anchor_ref, schedule_rule: F4_V1_RULE, shift_intent: { kind: "none" },
    title: "t", window_start: "2029-03-01", window_end: "2029-03-07", guide_version: 1, guide_hash: "v1",
    created_at: timestamp(), updated_at: timestamp(),
  };
  if (seed === "pending") {
    await f.todoRef("t").set({ ...common, subscription_id: f.subscriptionRef.id, status: "pending" });
  } else if (seed === "upgradeArchived") {
    // As a previous upgrade's removal left it (guide-upgrade-finalize.js).
    await f.todoRef("t").set({
      ...common, subscription_id: null, status: "archived", previous_status: "pending",
      archived_by: "system", archived_at: timestamp(), pending_purge_at: GT_FAR(),
    });
  } else if (seed === "linkedSystemArchived") {
    // A system archive that kept its link and has no mark: the member cascade before it marked its Todos.
    await f.todoRef("t").set({
      ...common, subscription_id: f.subscriptionRef.id, status: "archived", previous_status: "pending",
      archived_by: "system", archived_at: timestamp(), pending_purge_at: GT_FAR(),
    });
  } else throw new Error("unknown seed " + seed);
}

const gtStrip = (doc) => {
  if (!doc) return doc;
  const { pending_generation: _stage, updated_at: _at, ...rest } = doc;
  return rest;
};

// An add slot that an upgrade staged and did not write must stay a slot for the next upgrade: archived by the system,
// unlinked (subscription_id null), no stage, still at its old version.
async function gtAssertSlot(ref) {
  const doc = await read(ref);
  assert.equal(doc?.status, "archived", JSON.stringify(doc));
  assert.equal(doc.archived_by, "system");
  assert.equal(doc.subscription_id, null);
  assert.equal(doc.guide_version, 1);
  assert.equal(doc.pending_generation ?? null, null);
}

const gtTrigger = async (f, version, items, at = GT_RESUMED) => {
  const guide = { guide_id: f.guideId, guide_version: version, hash: `v${version}`, items };
  const result = await applyCriticalGuideUpgrade(DATABASE_ID, f.guideId, guide, version, at, { familyId: f.familyRef.id });
  assert.deepEqual(result.results.map((r) => r.state), ["completed"], JSON.stringify(result));
};
const GT_LATER = gtItem("2030-07-01");

async function runGtRow(row) {
  const v2 = row.v2 || [row.item === "remove" ? gtOther : gtItem(row.start || GT_KEEP_START)];
  const f = await f16Fixture(`gt-${row.id}`, v2);
  await gtSeed(f, row.seed);
  const ref = f.todoRef("t");
  let snapshot = await read(ref);
  const mutate = async () => {
    await GT_MUTATIONS[row.mutate](ref);
    snapshot = await read(ref);
  };
  if (row.when === "before") await mutate();
  if (row.run) {
    await row.run(f);
  } else if (row.sameVersion) {
    const app = () => upgradeGuide(DATABASE_ID, f.payload, GT_STAGED);
    const trigger = (at) => applyCriticalGuideUpgrade(DATABASE_ID, f.guideId, f.guide, 2, at, { familyId: f.familyRef.id });
    if (row.sameVersion === "appThenTrigger") {
      await interruptAfterStaging(app);
      const result = await trigger(GT_RESUMED);
      assert.deepEqual(result.results.map((r) => r.state), ["completed"], JSON.stringify(result));
    } else {
      await interruptAfterStaging(() => trigger(GT_STAGED));
      const subscription = await read(f.subscriptionRef);
      const result = await upgradeGuide(DATABASE_ID, {
        ...f.payload, operationId: id(`gt-${row.id}-app`), expectedSubscriptionUpdatedAt: subscription.updated_at,
      }, GT_RESUMED);
      assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
    }
  } else if (row.v3) {
    await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f.payload, GT_STAGED));
    if (row.when === "between") await mutate();
    const v3 = { guide_id: f.guideId, active_version: 3, active_hash: "v3", hash: "v3", items: row.v3 };
    await db.collection("guides").doc(f.guideId).set(v3);
    const result = await applyCriticalGuideUpgrade(DATABASE_ID, f.guideId, v3, 3, GT_RESUMED, { familyId: f.familyRef.id });
    assert.deepEqual(result.results.map((r) => r.state), ["completed"], JSON.stringify(result));
  } else if (row.resumed || row.when === "between") {
    await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f.payload, row.stagedOn || GT_STAGED));
    if (row.when === "between") await mutate();
    const result = await upgradeGuide(DATABASE_ID, f.payload, GT_RESUMED);
    assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  } else {
    let raced = false;
    if (row.when === "inCall") {
      setAnchorRecalculationHooks({ guideFinalizerPage: async () => { if (!raced) { raced = true; await mutate(); } } });
    }
    try {
      const result = await upgradeGuide(DATABASE_ID, f.payload, GT_STAGED);
      assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
    } finally {
      setAnchorRecalculationHooks();
    }
  }
  const doc = await read(ref);
  const version = row.version || (row.v3 ? 3 : 2);
  switch (row.expect) {
    case "upgraded":
      assert.equal(doc?.status, "pending", JSON.stringify(doc));
      assert.equal(doc.window_start, row.expectStart || GT_KEEP_START);
      assert.equal(doc.guide_version, version);
      assert.equal(doc.subscription_id, f.subscriptionRef.id);
      assert.equal(doc.pending_generation ?? null, null);
      break;
    case "archived":
      assert.equal(doc?.status, "archived", JSON.stringify(doc));
      assert.equal(doc.archived_by, "system");
      assert.equal(doc.previous_status, "pending");
      assert.equal(doc.subscription_id, null);
      assert.equal(doc.pending_generation ?? null, null);
      break;
    case "unchanged":
      assert.deepEqual(gtStrip(doc), gtStrip(snapshot), "only the stage may go");
      assert.equal(doc?.pending_generation ?? null, null);
      break;
    case "untouched":
      assert.deepEqual(doc, snapshot);
      break;
    case "slotKept":
      await gtAssertSlot(ref);
      break;
    case "absent":
      assert.equal(doc, null, JSON.stringify(doc));
      break;
    default: throw new Error("unknown expectation " + row.expect);
  }
}

const GT_ROWS = [
  // keep: the item is in the target version; the Todo was pending and unpinned when staged.
  { id: "K01", item: "keep", seed: "pending", expect: "upgraded" },
  { id: "K02", item: "keep", seed: "pending", mutate: "shifted", when: "inCall", expect: "upgraded", expectStart: "2030-03-02" },
  { id: "K03", item: "keep", seed: "pending", mutate: "shifted", when: "between", expect: "upgraded", expectStart: "2030-03-02" },
  { id: "K04", item: "keep", seed: "pending", mutate: "done", when: "inCall", expect: "unchanged" },
  { id: "K05", item: "keep", seed: "pending", mutate: "done", when: "between", expect: "unchanged" },
  { id: "K06", item: "keep", seed: "pending", mutate: "skipped", when: "inCall", expect: "unchanged" },
  { id: "K07", item: "keep", seed: "pending", mutate: "skipped", when: "between", expect: "unchanged" },
  { id: "K08", item: "keep", seed: "pending", mutate: "pinned", when: "inCall", expect: "unchanged" },
  { id: "K09", item: "keep", seed: "pending", mutate: "pinned", when: "between", expect: "unchanged" },
  { id: "K10", item: "keep", seed: "pending", mutate: "parentArchived", when: "inCall", expect: "unchanged" },
  { id: "K11", item: "keep", seed: "pending", mutate: "parentArchived", when: "between", expect: "unchanged" },
  { id: "K12", item: "keep", seed: "pending", mutate: "deleted", when: "inCall", expect: "absent" },
  { id: "K13", item: "keep", seed: "pending", mutate: "deleted", when: "between", expect: "upgraded" },
  { id: "K14", item: "keep", seed: "pending", resumed: true, expect: "upgraded" },
  // keep, not a target: terminal, pinned or archived before the upgrade.
  { id: "K15", item: "keep", seed: "pending", mutate: "done", when: "before", expect: "untouched" },
  { id: "K16", item: "keep", seed: "pending", mutate: "pinned", when: "before", expect: "untouched" },
  { id: "K17", item: "keep", seed: "pending", mutate: "parentArchived", when: "before", expect: "untouched" },
  // remove: the item is gone from the target version.
  { id: "R01", item: "remove", seed: "pending", expect: "archived" },
  { id: "R02", item: "remove", seed: "pending", mutate: "shifted", when: "inCall", expect: "archived" },
  { id: "R03", item: "remove", seed: "pending", mutate: "shifted", when: "between", expect: "archived" },
  { id: "R04", item: "remove", seed: "pending", mutate: "done", when: "inCall", expect: "unchanged" },
  { id: "R05", item: "remove", seed: "pending", mutate: "done", when: "between", expect: "unchanged" },
  { id: "R06", item: "remove", seed: "pending", mutate: "skipped", when: "inCall", expect: "unchanged" },
  { id: "R07", item: "remove", seed: "pending", mutate: "skipped", when: "between", expect: "unchanged" },
  { id: "R08", item: "remove", seed: "pending", mutate: "pinned", when: "inCall", expect: "unchanged" },
  { id: "R09", item: "remove", seed: "pending", mutate: "pinned", when: "between", expect: "unchanged" },
  { id: "R10", item: "remove", seed: "pending", mutate: "parentArchived", when: "inCall", expect: "unchanged" },
  { id: "R11", item: "remove", seed: "pending", mutate: "parentArchived", when: "between", expect: "unchanged" },
  { id: "R12", item: "remove", seed: "pending", mutate: "deleted", when: "inCall", expect: "absent" },
  { id: "R13", item: "remove", seed: "pending", mutate: "deleted", when: "between", expect: "absent" },
  { id: "R14", item: "remove", seed: "pending", resumed: true, expect: "archived" },
  { id: "R15", item: "remove", seed: "pending", mutate: "done", when: "before", expect: "untouched" },
  { id: "R16", item: "remove", seed: "pending", mutate: "parentArchived", when: "before", expect: "untouched" },
  // add: the item is new in the target version and has no document.
  { id: "A01", item: "add", seed: "none", expect: "upgraded" },
  { id: "A02", item: "add", seed: "none", resumed: true, expect: "upgraded" },
  { id: "A03", item: "add", seed: "none", start: "2026-11-10", expect: "absent" },
  { id: "A04", item: "add", seed: "none", start: "2026-11-10", resumed: true, stagedOn: new Date("2026-11-01T12:00:00Z"), expect: "absent" },
  // re-add: the item returns over the document a previous upgrade's removal archived.
  { id: "S01", item: "add", seed: "upgradeArchived", expect: "upgraded" },
  { id: "S02", item: "add", seed: "upgradeArchived", resumed: true, expect: "upgraded" },
  { id: "S03", item: "add", seed: "upgradeArchived", mutate: "restored", when: "inCall", expect: "upgraded" },
  { id: "S04", item: "add", seed: "upgradeArchived", mutate: "restored", when: "between", expect: "upgraded" },
  { id: "S05", item: "add", seed: "upgradeArchived", mutate: "restoredThenParentArchived", when: "inCall", expect: "unchanged" },
  { id: "S06", item: "add", seed: "upgradeArchived", mutate: "restoredThenParentArchived", when: "between", expect: "unchanged" },
  { id: "S07", item: "add", seed: "upgradeArchived", start: "2026-11-10", expect: "untouched" },
  { id: "S08", item: "add", seed: "upgradeArchived", start: "2026-11-10", resumed: true, stagedOn: new Date("2026-11-01T12:00:00Z"), expect: "slotKept" },
  { id: "S09", item: "remove", seed: "upgradeArchived", expect: "untouched" },
  // superseded: a v2 call is interrupted after staging, then v3 is published and runs as a new operation.
  { id: "V01", item: "keep", seed: "pending", v3: [gtItem(GT_V3_START)], expect: "upgraded", expectStart: GT_V3_START },
  { id: "V02", item: "add", seed: "none", v3: [gtItem(GT_V3_START)], expect: "upgraded", expectStart: GT_V3_START },
  { id: "V03", item: "add", seed: "upgradeArchived", v3: [gtItem(GT_V3_START)], expect: "upgraded", expectStart: GT_V3_START },
  { id: "V04", item: "remove", seed: "pending", v3: [gtItem(GT_V3_START)], expect: "upgraded", expectStart: GT_V3_START },
  { id: "V05", item: "add", seed: "none", v3: [gtOther], expect: "absent" },
  { id: "V06", item: "keep", seed: "pending", mutate: "done", when: "between", v3: [gtItem(GT_V3_START)], expect: "unchanged" },
  // review of the table (advisor): a linked system archive, the member cascade, a slot the parent changed before the
  // call, and two operations of the same version.
  { id: "X01", item: "keep", seed: "linkedSystemArchived", expect: "untouched" },
  { id: "C01", item: "keep", seed: "pending", mutate: "cascadeArchived", when: "inCall", expect: "unchanged" },
  { id: "C02", item: "keep", seed: "pending", mutate: "cascadeArchived", when: "between", expect: "unchanged" },
  { id: "C03", item: "remove", seed: "pending", mutate: "cascadeArchived", when: "between", expect: "unchanged" },
  { id: "C04", item: "add", seed: "upgradeArchived", mutate: "restoredThenCascadeArchived", when: "between", expect: "unchanged" },
  { id: "B01", item: "add", seed: "upgradeArchived", mutate: "restored", when: "before", expect: "upgraded" },
  { id: "B02", item: "add", seed: "upgradeArchived", mutate: "restoredThenDone", when: "before", expect: "untouched" },
  { id: "B03", item: "add", seed: "upgradeArchived", mutate: "restoredThenParentArchived", when: "before", expect: "untouched" },
  { id: "Y01", item: "add", seed: "none", sameVersion: "appThenTrigger", expect: "upgraded" },
  { id: "Y02", item: "keep", seed: "pending", sameVersion: "triggerThenApp", expect: "upgraded" },
  { id: "Y03", item: "add", seed: "upgradeArchived", sameVersion: "appThenTrigger", expect: "upgraded" },
  // review r3: a re-add whose add this call does not write must give the slot back, so the next version re-adds it.
  { id: "N01", item: "add", seed: "upgradeArchived", version: 4, expect: "upgraded", expectStart: "2030-07-01",
    run: async (f) => {
      await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f.payload, GT_STAGED));
      await gtTrigger(f, 3, [gtOther]);
      await gtAssertSlot(f.todoRef("t"));
      await gtTrigger(f, 4, [GT_LATER]);
    } },
  { id: "N02", item: "add", seed: "upgradeArchived", start: "2026-11-10", version: 3, expect: "upgraded", expectStart: "2030-07-01",
    run: async (f) => {
      await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f.payload, new Date("2026-11-01T12:00:00Z")));
      const resumed = await upgradeGuide(DATABASE_ID, f.payload, GT_RESUMED);
      assert.equal(resumed.results?.[0]?.state, "completed", JSON.stringify(resumed));
      await gtAssertSlot(f.todoRef("t"));
      await gtTrigger(f, 3, [GT_LATER]);
    } },
  { id: "N03", item: "add", seed: "upgradeArchived", version: 3, expect: "upgraded", expectStart: "2030-07-01",
    run: async (f) => {
      await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f.payload, GT_STAGED));
      const { uid, familyId, actorMemberId, guideId, subjectMemberId } = f.payload;
      await unsubscribeGuide(DATABASE_ID, { uid, familyId, actorMemberId, guideId, subjectMemberId, operationId: id(`gt-N03-unsubscribe`) });
      await gtAssertSlot(f.todoRef("t"));
      await f.subscriptionRef.update({ unsubscribed_at: null, active: true, updated_at: timestamp() });
      await gtTrigger(f, 3, [GT_LATER]);
    } },
];

for (const row of GT_ROWS) {
  test(`guide upgrade case table ${row.id}: ${row.item}, ${row.seed}${row.mutate ? `, ${row.mutate} ${row.when}` : ""}${row.resumed ? ", resumed" : ""}${row.v3 ? ", v3 supersedes" : ""}${row.sameVersion ? `, ${row.sameVersion}` : ""}${row.run ? ", then a later version" : ""} -> ${row.expect}`, () => runGtRow(row));
}

test("OQ2 created_by_member_id: a staged hidden add carries the key before it is finalized", async () => {
  const f = await f16Fixture("gt-created-by-staged", [gtItem(GT_KEEP_START)]);
  await interruptAfterStaging(() => upgradeGuide(DATABASE_ID, f.payload, GT_STAGED));
  const hidden = await read(f.todoRef("t"));
  assert.equal(hidden?.status, undefined, JSON.stringify(hidden));
  assert.ok(Object.prototype.hasOwnProperty.call(hidden, "created_by_member_id"), JSON.stringify(hidden));
  assert.equal(hidden.created_by_member_id, null);
});

test("OQ2 created_by_member_id: a Guide upgrade's new add has no creator, and a re-add keeps the creator it had", async () => {
  const f = await f16Fixture("gt-created-by", [gtItem(GT_KEEP_START), f16Item("fresh", "2030-05-01", 7)]);
  await gtSeed(f, "upgradeArchived");
  await f.todoRef("t").update({ created_by_member_id: "parent" });
  const result = await upgradeGuide(DATABASE_ID, f.payload, GT_STAGED);
  assert.equal(result.results?.[0]?.state, "completed", JSON.stringify(result));
  const readded = await read(f.todoRef("t"));
  assert.equal(readded.status, "pending");
  assert.equal(readded.created_by_member_id, "parent");
  const fresh = await read(f.todoRef("fresh"));
  assert.equal(fresh.status, "pending");
  assert.equal(fresh.created_by_member_id, null);
});

test("#104: an upgrade to the version the subscription already has, under a new hash, writes nothing", async () => {
  const f16 = await f16Fixture("guide-104-same-version", [f16Item("same-version-item", "2027-03-01", 7)]);
  const before = await read(f16.subscriptionRef);
  await f16.subscriptionRef.update({ guide_version: 2, guide_hash: "v2-earlier" });
  const subscription = await read(f16.subscriptionRef);
  const todoRef = f16.todoRef("same-version-item");
  await todoRef.set({
    guide_id: f16.guideId, subscription_id: f16.subscriptionRef.id, source_guide_item_id: "same-version-item",
    subject_member_id: before.subject_member_id, subject_kind: "member", anchor_ref: before.anchor_ref,
    schedule_rule: f16Item("same-version-item", "2027-03-01", 7).schedule_rule, shift_intent: { kind: "none" },
    status: "pending", title: "same-version-item earlier", window_start: "2027-03-01", window_end: "2027-03-07",
    precision: "week", guide_version: 2, generation_operation_id: "earlier-operation",
    created_at: before.updated_at, updated_at: before.updated_at,
  });
  const todo = await read(todoRef);

  const result = await upgradeGuide(DATABASE_ID, {
    ...f16.payload, today: "2026-11-24", expectedSubscriptionUpdatedAt: subscription.updated_at,
  }, new Date("2026-11-24T12:00:00Z"));
  assert.deepEqual(result.results, [], JSON.stringify(result));
  assert.deepEqual(await read(todoRef), todo);
  assert.deepEqual(await read(f16.subscriptionRef), subscription);
  assert.equal((await f16.familyRef.collection("lifecycleOperations").get()).size, 0);
});
