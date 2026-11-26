// Emulator integration: a parent corrects a child's birth date through the
// client (Firestore Rules enforced) and the member-update trigger recalculates
// anchor-relative Todos. Requires auth + firestore + functions emulators.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const admin = require("firebase-admin");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");
const { resumeAnchorRecalculation } = require("../src/firestore-adapter");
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
const app = admin.initializeApp({ projectId: PROJECT_ID }, `birth-${runId}`);
const db = getFirestore(app);
require("./support/todo-creator-scan").installTodoCreatorScan(test, () => db);
const auth = admin.auth(app);
const firestoreRestBase = `http://${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents`;
const id = (label) => `${label}-${runId}`;
test.before(() => assertEmulatorEnforcesRules({ firestoreHost: FIRESTORE_HOST, projectId: PROJECT_ID, databaseId: DATABASE_ID }));
const civil = (value) => Timestamp.fromDate(new Date(`${value}T00:00:00Z`));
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

async function fixture(label, anchors) {
  const user = await authenticatedUser(label);
  const familyId = id(`${label}-family`);
  const familyRef = db.collection("family").doc(familyId);
  const createdAt = Timestamp.now();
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
    birth_date: civil("1985-01-01"), archived_at: null, deleted_at: null,
    created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef.collection("members").doc(childId), {
    name: "Child", role: "child", gender: "unknown", user_id: null, is_born: true,
    birth_date: civil("2018-01-01"), birth_civil_date: "2018-01-01", anchors,
    archived_at: null, deleted_at: null, created_at: createdAt, updated_at: createdAt,
  });
  batch.set(familyRef.collection("todos").doc(id(`${label}-todo`)), {
    guide_id: id(`${label}-guide`), subscription_id: id(`${label}-sub`), source_guide_item_id: "dose-1",
    subject_member_id: childId, status: "pending", title: "Dose 1", precision: "day",
    window_start: "2018-01-08", window_end: "2018-01-08",
    anchor_ref: { owner_member_id: childId, kind: "birth_date" },
    schedule_rule: { calendar: "gregorian", distance: { day: 7 } },
    shift_intent: { kind: "none" }, created_at: createdAt, updated_at: createdAt,
  });
  await batch.commit();
  return { user, familyId, familyRef, childId, todoId: `${label}-${runId}`, todoDocId: id(`${label}-todo`) };
}

// A client write: bearer token, updateMask, so Firestore Rules run on it.
async function clientUpdate(familyId, memberId, token, fields) {
  const mask = Object.keys(fields).map((key) => `updateMask.fieldPaths=${encodeURIComponent(key)}`).join("&");
  return fetch(
    `${firestoreRestBase}/family/${familyId}/members/${memberId}?${mask}`,
    {
      method: "PATCH",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify({ fields: Object.fromEntries(Object.entries(fields).map(([key, value]) => [key, encodeField(value)])) }),
    },
  );
}

async function waitForTriggeredRecalculation(familyRef, todoDocId, timeoutMs = 600000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const snapshot = await familyRef.collection("lifecycleOperations")
      .where("type", "==", "member-anchor-recalc-v2").get();
    for (const document of snapshot.docs) {
      const operation = document.data();
      assert.notEqual(operation.state, "failedPermanent", "the member update trigger failed permanently");
      const item = await familyRef.collection("lifecycleOperationTargets")
        .doc(operation.operation_id).collection("items").doc("000000000000").get();
      if (item.exists) {
        const current = (await document.ref.get()).data();
        assert.equal(item.data().targetId, todoDocId);
        assert.equal(Number(current.targetCount), 1);
        assert.equal(current.state, "generatingTargets");
        return current;
      }
    }
    if (Date.now() > deadline) assert.fail("the member update trigger did not generate a recalculation target");
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
}

async function runToTerminal(familyId, operationId) {
  let state = "generatingTargets";
  for (let index = 0; index < 20 && !["completed", "superseded", "failedPermanent"].includes(state); index += 1) {
    state = (await resumeAnchorRecalculation(DATABASE_ID, familyId, operationId)).state;
  }
  return state;
}

test.after(async () => { await app.delete(); });

test("client birth_date correction recalculates a member whose anchors still hold the old date", async () => {
  const { user, familyId, familyRef, childId, todoDocId } = await fixture("stale-anchor", [
    { member_id: "child", kind: "birth_date", date: civil("2018-01-01") },
  ]);

  const response = await clientUpdate(familyId, childId, user.idToken, {
    birth_date: civil("2019-01-01"),
    birth_civil_date: "2019-01-01",
    updated_at: new Date(),
  });
  assert.equal(response.ok, true, `Firestore Rules rejected the correction: ${await response.text()}`);

  const operation = await waitForTriggeredRecalculation(familyRef, todoDocId);
  assert.equal(await runToTerminal(familyId, operation.operation_id), "completed");

  const todo = (await familyRef.collection("todos").doc(todoDocId).get()).data();
  assert.equal(todo.window_start, "2019-01-08");
  assert.equal(todo.window_end, "2019-01-08");
});

test("client writes birth_date and the canonical birth_date anchor together", async () => {
  const { user, familyId, familyRef, childId, todoDocId } = await fixture("canonical-anchor", [
    { member_id: "child", kind: "birth_date", date: civil("2018-01-01") },
  ]);

  const response = await clientUpdate(familyId, childId, user.idToken, {
    birth_date: civil("2019-01-01"),
    birth_civil_date: "2019-01-01",
    anchors: [{ member_id: "child", kind: "birth_date", date: civil("2019-01-01") }],
    updated_at: new Date(),
  });
  assert.equal(response.ok, true, `Firestore Rules rejected the correction: ${await response.text()}`);

  const operation = await waitForTriggeredRecalculation(familyRef, todoDocId);
  assert.equal(await runToTerminal(familyId, operation.operation_id), "completed");

  const member = (await familyRef.collection("members").doc(childId).get()).data();
  assert.equal(iso(member.anchors[0].date), "2019-01-01T00:00:00.000Z");
  const todo = (await familyRef.collection("todos").doc(todoDocId).get()).data();
  assert.equal(todo.window_start, "2019-01-08");
});
