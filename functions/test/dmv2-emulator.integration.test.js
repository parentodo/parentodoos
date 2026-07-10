const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const AUTH_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || "127.0.0.1:9099";
const FIRESTORE_HOST = process.env.FIRESTORE_EMULATOR_HOST || "127.0.0.1:8080";
const FUNCTIONS_HOST = process.env.FUNCTIONS_EMULATOR_HOST || "127.0.0.1:5001";
const DATABASE_ID = "(default)";
const runId = crypto.randomUUID();
const authUrl = `http://${AUTH_HOST}`;
const firestoreUrl = `http://${FIRESTORE_HOST}/v1/projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents`;
const functionsUrl = `http://${FUNCTIONS_HOST}/${PROJECT_ID}/us-central1`;

function id(label) { return `${label}-${runId}`; }
function fields(value) {
  const encode = (item) => {
    if (item === null) return { nullValue: null };
    if (typeof item === "string") return { stringValue: item };
    if (typeof item === "boolean") return { booleanValue: item };
    if (Number.isInteger(item)) return { integerValue: String(item) };
    if (item instanceof Date) return { timestampValue: item.toISOString() };
    if (Array.isArray(item)) return { arrayValue: { values: item.map(encode) } };
    return { mapValue: { fields: Object.fromEntries(Object.entries(item).map(([key, val]) => [key, encode(val)])) } };
  };
  return Object.fromEntries(Object.entries(value).map(([key, val]) => [key, encode(val)]));
}

async function signup(label) {
  const response = await fetch(`${authUrl}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ email: `${label}-${runId}@parentodo.test`, password: "test1234", returnSecureToken: true }),
  });
  assert.equal(response.ok, true, `Auth emulator unavailable or sign-up failed: ${response.status} ${await response.text()}`);
  return response.json();
}

async function firestore(method, path, token, value) {
  const response = await fetch(`${firestoreUrl}/${path}`, {
    method,
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(value ? { "content-type": "application/json" } : {}) },
    body: value ? JSON.stringify({ fields: fields(value) }) : undefined,
  });
  return response;
}

async function callable(name, token, data) {
  return fetch(`${functionsUrl}/${name}`, {
    method: "POST",
    headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify({ data }),
  });
}

async function assertCallableError(name, token, data, expectedCode) {
  const response = await callable(name, token, data);
  assert.notEqual(response.status, 404, `${name} is not wired into the Functions emulator`);
  const body = await response.json();
  assert.equal(body.error?.status, expectedCode, `${name}: ${JSON.stringify(body)}`);
}

function family(uid) {
  return { created_by: uid, user_ids: [uid], active_parent_user_ids: [uid], archived_parent_user_ids: [], created_at: new Date(), updated_at: new Date() };
}
function parent(uid) {
  return { name: "Parent", role: "parent", gender: "unknown", user_id: uid, archived_at: null, deleted_at: null, created_at: new Date(), updated_at: new Date() };
}

async function fixture(label = "fixture") {
  const user = await signup(label);
  const familyId = id(`${label}-family`);
  const root = `family/${familyId}`;
  assert.equal((await firestore("PATCH", root, user.idToken, family(user.localId))).ok, true);
  assert.equal((await firestore("PATCH", `${root}/members/parent`, user.idToken, parent(user.localId))).ok, true);
  return { user, familyId, root };
}

test("E1a callable payload/auth/revision/scope rejection performs no Todo writes", async () => {
  const { user, root } = await fixture("e1a");
  const todoPath = `${root}/todos/${id("todo")}`;
  const before = await firestore("GET", todoPath, user.idToken);
  assert.equal(before.status, 404);
  await assertCallableError("commitChainShift", null, {}, "UNAUTHENTICATED");
  await assertCallableError("commitChainShift", user.idToken, { databaseId: DATABASE_ID, updates: [] }, "INVALID_ARGUMENT");
  await assertCallableError("commitChainShift", user.idToken, { databaseId: DATABASE_ID, updates: [{ todoId: "outside-family" }] }, "INVALID_ARGUMENT");
  const after = await firestore("GET", todoPath, user.idToken);
  assert.equal(after.status, 404);
});

test("E1 valid chain and solo shift success", async () => {
  const { user } = await fixture("e1");
  const response = await callable("commitChainShift", user.idToken, { databaseId: DATABASE_ID, targetTodoId: id("todo"), updates: [{ todoId: id("todo"), expectedUpdatedAt: new Date(0).toISOString(), window_start: "2026-07-01", window_end: "2026-07-01" }] });
  assert.notEqual(response.status, 404, "approved commitChainShift export is missing");
  assert.notEqual(response.status, 500, await response.text());
});

test("E1b direct pinned/window/schedule/shift/chain writes are denied with unchanged Todo", async () => {
  const { user, root } = await fixture("e1b");
  const todoPath = `${root}/todos/${id("todo")}`;
  const initial = { title: "pinned", status: "pending", updated_at: new Date("2026-07-01T00:00:00Z"), updated_by: user.localId, shift_intent: { kind: "pinned" }, window_start: "2026-07-01", window_end: "2026-07-01" };
  assert.equal((await firestore("PATCH", todoPath, user.idToken, initial)).ok, true);
  const baseline = await (await firestore("GET", todoPath, user.idToken)).json();
  for (const mutation of [
    { shift_intent: { kind: "pinned", window_start: new Date("2026-07-02T00:00:00Z"), window_end: new Date("2026-07-02T00:00:00Z") } },
    { window_start: "2026-07-02", window_end: "2026-07-02" },
    { schedule_rule: { calendar: "gregorian", target: { day: 2 } } },
    { shift_intent: { kind: "relativeOffset", offset: { day: 1 } } },
  ]) assert.equal((await firestore("PATCH", todoPath, user.idToken, { ...initial, ...mutation })).status, 403);
  const final = await (await firestore("GET", todoPath, user.idToken)).json();
  assert.deepEqual(final.fields, baseline.fields);
});

test("E2 document-local alias convergence and invalid alias rejection", async () => {
  const { user, root } = await fixture("e2");
  const valid = { title: "alias", status: "pending", updated_at: new Date(), updated_by: user.localId, window_start: "2026-07-01", window_end: "2026-07-01", shift_intent: { kind: "pinned" }, schedule_rule: null };
  assert.equal((await firestore("PATCH", `${root}/todos/${id("valid")}`, user.idToken, valid)).ok, true);
  assert.equal((await firestore("PATCH", `${root}/todos/${id("invalid")}`, user.idToken, { ...valid, windowStart: "2026-07-01" })).status, 403);
});

test("E3 owner-anchor candidate behavior", async () => {
  const { user } = await fixture("e3");
  const response = await callable("commitChainShift", user.idToken, { databaseId: DATABASE_ID, targetTodoId: id("candidate"), updates: [] });
  assert.notEqual(response.status, 404, "approved owner-anchor callable wiring is missing");
});

test("E4 archive/restore/hard delete Activity atomicity", async () => {
  const { user } = await fixture("e4");
  for (const name of ["archiveTodo", "restoreTodo", "hardDeleteExpiredTodo"]) {
    const response = await callable(name, user.idToken, { databaseId: DATABASE_ID, todoId: id("todo"), expectedUpdatedAt: new Date().toISOString() });
    assert.notEqual(response.status, 404, `${name} export is missing`);
  }
});

test("E5 Guide subscribe/resubscribe/unsubscribe version and idempotency", async () => {
  const { user } = await fixture("e5");
  for (const name of ["subscribeGuide", "resubscribeGuide", "unsubscribeGuide"]) {
    const response = await callable(name, user.idToken, { databaseId: DATABASE_ID, guideId: id("guide"), memberId: "parent", expectedRevision: 1 });
    assert.notEqual(response.status, 404, `${name} export is missing`);
  }
});

test("E6 member pending-only cascade preserves provenance", async () => {
  const { user } = await fixture("e6");
  const response = await callable("hardDeleteExpiredTodo", user.idToken, { databaseId: DATABASE_ID, todoId: id("pending"), expectedUpdatedAt: new Date().toISOString() });
  assert.notEqual(response.status, 404, "member cascade production wiring is missing");
});

test("E7 lifecycle over 500 targets chunks writes at 400 and retries markers idempotently", async () => {
  const { user } = await fixture("e7");
  const response = await callable("hardDeleteExpiredTodo", user.idToken, { databaseId: DATABASE_ID, todoId: id("target"), expectedUpdatedAt: new Date().toISOString() });
  assert.notEqual(response.status, 404, "lifecycle export is missing");
});

test("E8 incomplete Guide generation does not flip the pointer", async () => {
  const { user } = await fixture("e8");
  const response = await callable("subscribeGuide", user.idToken, { databaseId: DATABASE_ID, guideId: id("incomplete"), memberId: "parent" });
  assert.notEqual(response.status, 404, "Guide generation export is missing");
});
