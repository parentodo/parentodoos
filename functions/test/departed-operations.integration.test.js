// Emulator integration (LC5): a parent leaves a family and the member-update trigger ends the queued op docs that
// parent can no longer write. Requires auth + firestore + functions emulators with firestore.rules enforced.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const admin = require("firebase-admin");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");
const { endDepartedParentOperations } = require("../src/departed-operations");
const { assertEmulatorEnforcesRules } = require("./emulator-rules-probe");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const AUTH_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || "127.0.0.1:9099";
const FIRESTORE_HOST = process.env.FIRESTORE_EMULATOR_HOST || "127.0.0.1:8080";
const DATABASE_ID = process.env.FIRESTORE_DATABASE_ID || "(default)";
const missing = [
  ["FIREBASE_AUTH_EMULATOR_HOST", process.env.FIREBASE_AUTH_EMULATOR_HOST],
  ["FIRESTORE_EMULATOR_HOST", process.env.FIRESTORE_EMULATOR_HOST],
  ["FUNCTIONS_EMULATOR_HOST", process.env.FUNCTIONS_EMULATOR_HOST],
].filter(([, value]) => !value).map(([name]) => name);
if (missing.length > 0) {
  throw new Error(`Emulator integration prerequisites missing: set ${missing.join(", ")}.`);
}

const runId = crypto.randomUUID();
admin.initializeApp({ projectId: PROJECT_ID });
const app = admin.initializeApp({ projectId: PROJECT_ID }, `departed-${runId}`);
const db = getFirestore(app);
const auth = admin.auth(app);
const firestoreRestBase = `http://${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents`;
const id = (label) => `${label}-${runId}`;
const TRIGGER_WAIT_MS = 600000;
test.before(() => assertEmulatorEnforcesRules({ firestoreHost: FIRESTORE_HOST, projectId: PROJECT_ID, databaseId: DATABASE_ID }));
test.after(async () => { await app.delete(); });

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

const QUEUED_AT = Timestamp.fromDate(new Date("2026-11-01T00:00:00Z"));

function operation(type, uid, memberId, payload, overrides = {}) {
  return {
    schema_version: 1, type, actor_uid: uid, actor_member_id: memberId, payload,
    created_at: QUEUED_AT, state: "queued", attempt_count: 0, last_error_code: null, updated_at: QUEUED_AT,
    ...overrides,
  };
}

// Two parents. The leaver holds: a queued shift, a queued permanent delete the server already applied (its receipt
// exists), a queued permanent delete whose receipt is not the success shape, and an op acknowledged long ago.
async function fixture(label) {
  const [stayer, leaver] = [await authenticatedUser(`${label}-stayer`), await authenticatedUser(`${label}-leaver`)];
  const familyId = id(`${label}-family`);
  const familyRef = db.collection("family").doc(familyId);
  const now = Timestamp.now();
  const batch = db.batch();
  const parent = (user) => ({
    name: "Parent", role: "parent", gender: "unknown", user_id: user.uid,
    birth_date: Timestamp.fromDate(new Date("1985-01-01T00:00:00Z")), birth_civil_date: "1985-01-01",
    archived_at: null, deleted_at: null, created_at: now, updated_at: now,
  });
  batch.set(db.collection("users").doc(stayer.uid), { uid: stayer.uid, family_id: familyId, member_id: "stayer", created_at: now, updated_at: now });
  batch.set(db.collection("users").doc(leaver.uid), { uid: leaver.uid, family_id: familyId, member_id: "leaver", created_at: now, updated_at: now });
  batch.set(familyRef, {
    created_by: stayer.uid, user_ids: [stayer.uid, leaver.uid], active_parent_user_ids: [stayer.uid, leaver.uid],
    archived_parent_user_ids: [], deleted_at: null, created_at: now, updated_at: now,
  });
  batch.set(familyRef.collection("members").doc("stayer"), parent(stayer));
  batch.set(familyRef.collection("members").doc("leaver"), parent(leaver));
  const ops = familyRef.collection("operations");
  const shift = { target_todo_id: "todo-shift", offset: 1 };
  const remove = (todoId) => ({ todo_id: todoId, actor_member_id: "leaver", expected_updated_at: QUEUED_AT });
  batch.set(ops.doc("shift"), operation("scheduleShift", leaver.uid, "leaver", shift));
  batch.set(ops.doc("delete-applied"), operation("permanentlyDeleteTodo", leaver.uid, "leaver", remove("todo-gone")));
  batch.set(ops.doc("delete-odd-receipt"), operation("permanentlyDeleteTodo", leaver.uid, "leaver", remove("todo-kept")));
  batch.set(ops.doc("acknowledged"), operation("scheduleShift", leaver.uid, "leaver", shift, { state: "acknowledged" }));
  batch.set(ops.doc("stayer-shift"), operation("scheduleShift", stayer.uid, "stayer", shift));
  const receipts = familyRef.collection("operationReceipts");
  batch.set(receipts.doc("delete-applied"), { type: "permanentlyDeleteTodo", todo_id: "todo-gone", acknowledged_at: QUEUED_AT, updated_at: QUEUED_AT });
  batch.set(receipts.doc("delete-odd-receipt"), { type: "permanentlyDeleteTodo", todo_id: "another-todo", acknowledged_at: QUEUED_AT, updated_at: QUEUED_AT });
  await batch.commit();
  return { stayer, leaver, familyId, familyRef, ops };
}

// What departParent commits in one client transaction (FamilyDeletionLifecycle+Feature.swift:91-137).
async function depart({ stayer, leaver, familyRef }) {
  const now = Timestamp.now();
  const batch = db.batch();
  batch.update(familyRef, {
    user_ids: [stayer.uid], active_parent_user_ids: [stayer.uid], archived_parent_user_ids: [leaver.uid], updated_at: now,
  });
  batch.update(familyRef.collection("members").doc("leaver"), {
    archived_at: now, archived_by: leaver.uid, deletion_reason: "selfLeft", deleted_at: null,
    scheduled_hard_delete_at: null, updated_at: now,
  });
  batch.update(db.collection("users").doc(leaver.uid), { family_id: null, member_id: null, updated_at: now });
  await batch.commit();
}

async function states(ops) {
  const snapshot = await ops.get();
  return Object.fromEntries(snapshot.docs.map((doc) => [doc.id, {
    state: doc.data().state, code: doc.data().last_error_code, updatedAt: doc.data().updated_at.toMillis(),
  }]));
}

// Resolves on the snapshot in which the trigger has ended all three of the leaver's queued op docs. Each test's
// timeout bounds the wait.
async function waitForSweep(ops) {
  let stop = () => {};
  try {
    await new Promise((resolve, reject) => {
      stop = ops.onSnapshot((snapshot) => {
        const queued = new Set(snapshot.docs.filter((doc) => doc.data().state === "queued").map((doc) => doc.id));
        if (!["shift", "delete-applied", "delete-odd-receipt"].some((operationId) => queued.has(operationId))) resolve();
      }, reject);
    });
  } finally {
    stop();
  }
  return states(ops);
}

const clientGet = (familyId, operationId, token) => fetch(
  `${firestoreRestBase}/family/${familyId}/operations/${operationId}`,
  { headers: { authorization: `Bearer ${token}` } },
);

test("LC5: a parent's departure ends its queued op docs, and that parent's client can read the result", { timeout: TRIGGER_WAIT_MS }, async () => {
  const family = await fixture("depart");
  const { leaver, familyId, ops } = family;
  await depart(family);

  const swept = await waitForSweep(ops);
  assert.deepEqual([swept.shift.state, swept.shift.code], ["rejected", "permission_denied"]);
  assert.deepEqual([swept["delete-applied"].state, swept["delete-applied"].code], ["acknowledged", null],
    "an op whose receipt says ok was applied, so it is acknowledged");
  assert.deepEqual([swept["delete-odd-receipt"].state, swept["delete-odd-receipt"].code], ["rejected", "permission_denied"],
    "a receipt that is not this op's success receipt proves nothing");
  assert.deepEqual(swept.acknowledged, { state: "acknowledged", code: null, updatedAt: QUEUED_AT.toMillis() },
    "a terminal op doc is not written again");
  assert.deepEqual(swept["stayer-shift"], { state: "queued", code: null, updatedAt: QUEUED_AT.toMillis() },
    "another parent's queued op is not touched");
  for (const operationId of ["shift", "delete-applied", "delete-odd-receipt"]) {
    assert.ok(swept[operationId].updatedAt > QUEUED_AT.toMillis(), `${operationId} carries the sweep time for the purge`);
  }

  const read = await clientGet(familyId, "shift", leaver.idToken);
  assert.equal(read.status, 200, `Rules denied the departed parent's get of its own op doc: ${await read.clone().text()}`);
  assert.equal((await read.json()).fields.state.stringValue, "rejected");
  assert.equal((await clientGet(familyId, "stayer-shift", leaver.idToken)).status, 403);

  assert.deepEqual(await endDepartedParentOperations(DATABASE_ID, familyId, "leaver"), { acknowledged: 0, rejected: 0 });
  assert.deepEqual(await states(ops), swept, "a second sweep writes nothing");
});

test("LC5: the sweep writes nothing to op docs that are gone, and does not bring them back", { timeout: TRIGGER_WAIT_MS }, async () => {
  const family = await fixture("deleted");
  const { familyId, ops } = family;
  await depart(family);
  await waitForSweep(ops);
  // The account-deletion job deletes the departed uid's op docs (its step 2); a late or repeated trigger follows it.
  for (const operationId of ["shift", "delete-applied", "delete-odd-receipt", "acknowledged"]) await ops.doc(operationId).delete();

  assert.deepEqual(await endDepartedParentOperations(DATABASE_ID, familyId, "leaver"), { acknowledged: 0, rejected: 0 });
  assert.deepEqual(Object.keys(await states(ops)), ["stayer-shift"]);
});

test("LC5: the sweep leaves the queued op docs of a parent whose Member is active", async () => {
  const { familyId, ops } = await fixture("active");
  const before = await states(ops);

  assert.deepEqual(await endDepartedParentOperations(DATABASE_ID, familyId, "leaver"), { acknowledged: 0, rejected: 0 });
  assert.deepEqual(await states(ops), before);
});

test("LC5 F1: the sweep ends the op docs of a parent who left even when a peer restored its Member first", async () => {
  const family = await fixture("restored");
  const { stayer, leaver, familyId, familyRef, ops } = family;
  // departParent without the Member archive: the race in which restoreMember cleared archived_at before the
  // sweep ran. Rules still deny this actor (isActiveOperationActor needs it to be an active parent).
  const now = Timestamp.now();
  const batch = db.batch();
  batch.update(familyRef, {
    user_ids: [stayer.uid], active_parent_user_ids: [stayer.uid], archived_parent_user_ids: [leaver.uid], updated_at: now,
  });
  batch.update(db.collection("users").doc(leaver.uid), { family_id: null, member_id: null, updated_at: now });
  await batch.commit();

  assert.deepEqual(await endDepartedParentOperations(DATABASE_ID, familyId, "leaver"), { acknowledged: 1, rejected: 2 });
  const after = await states(ops);
  assert.equal(after.shift.state, "rejected");
  assert.equal(after["delete-applied"].state, "acknowledged");
  assert.equal(after["stayer-shift"].state, "queued");
});
