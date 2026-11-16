// Run: firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 "node scripts/verify/test-firestore-rules.js"

const AUTH_URL = process.env.FIREBASE_AUTH_EMULATOR_HOST
  ? `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`
  : "http://127.0.0.1:9099";
const FIRESTORE_URL = process.env.FIRESTORE_EMULATOR_HOST
  ? `http://${process.env.FIRESTORE_EMULATOR_HOST}`
  : "http://127.0.0.1:8080";
const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const DATABASE_ID = process.env.FIRESTORE_DATABASE_ID || "(default)";
const BASE = `${FIRESTORE_URL}/v1/projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents`;
const DOCUMENT_NAME_BASE = `projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents`;
const admin = require("../../functions/node_modules/firebase-admin");
const adminApp = admin.initializeApp({ projectId: PROJECT_ID }, `rules-harness-${Date.now()}`);
const adminDb = adminApp.firestore();

function decodeValue(value) {
  if (value == null || !value) return value;
  if ("nullValue" in value) return null;
  if ("stringValue" in value) return value.stringValue;
  if ("integerValue" in value) return Number(value.integerValue);
  if ("doubleValue" in value) return value.doubleValue;
  if ("booleanValue" in value) return value.booleanValue;
  if ("timestampValue" in value) return new Date(value.timestampValue);
  if ("arrayValue" in value) return (value.arrayValue.values || []).map(decodeValue);
  if ("mapValue" in value) return Object.fromEntries(Object.entries(value.mapValue.fields || {}).map(([k, v]) => [k, decodeValue(v)]));
  throw new Error(`Unsupported fixture value: ${JSON.stringify(value)}`);
}

async function seedAdmin(path, fields) {
  await adminDb.doc(path).set(Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, decodeValue(v)])));
}

async function readAdmin(path) {
  const snapshot = await adminDb.doc(path).get();
  return snapshot.exists ? snapshot.data() : null;
}

const s = (value) => value == null ? { nullValue: null } : { stringValue: value };
const i = (value) => ({ integerValue: String(value) });
const d = (value) => ({ doubleValue: value });
const b = (value) => ({ booleanValue: value });
const ts = (value = new Date()) => ({ timestampValue: new Date(value).toISOString() });
const arr = (values) => ({ arrayValue: { values } });
const map = (fields) => ({ mapValue: { fields } });
const n = () => ({ nullValue: null });
const minutesFromNow = (minutes) => new Date(Date.now() + minutes * 60 * 1000);
function withServerTimestamps(fields, fieldPaths) {
  const omitted = new Set(fieldPaths);
  return {
    fields: Object.fromEntries(Object.entries(fields).filter(([key]) => !omitted.has(key))),
    transforms: fieldPaths.map(fieldPath => ({ fieldPath, setToServerValue: "REQUEST_TIME" })),
  };
}

let passed = 0;

async function signUp(label) {
  const res = await fetch(`${AUTH_URL}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      email: `${label}-${Date.now()}-${Math.random().toString(16).slice(2)}@parentodo.dev`,
      password: "test1234",
      returnSecureToken: true,
    }),
  });
  if (!res.ok) throw new Error(`signUp failed: ${res.status} ${await res.text()}`);
  return res.json();
}

async function firestore(method, path, token, fields, { seed = false } = {}) {
  const body = fields === undefined ? undefined : JSON.stringify({ fields });
  const protectedMutation = (path.includes("/todos/") || path.includes("/activities/"))
    && ["PATCH", "DELETE"].includes(method);
  const before = protectedMutation ? await readAdmin(path) : null;
  if (protectedMutation && seed && before == null) {
    await seedAdmin(path, fields || (path.includes("/activities/") ? activity() : validTodo()));
  }
  const seeded = protectedMutation ? await readAdmin(path) : null;
  if (protectedMutation && seed && !seeded) {
    throw new Error(`${path}: Admin fixture was not seeded before protected mutation`);
  }
  const res = await fetch(`${BASE}/${path}`, {
    method,
    headers: {
      ...(body ? { "Content-Type": "application/json" } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body,
  });
  if (protectedMutation && seeded && [401, 403].includes(res.status)) {
    const after = await readAdmin(path);
    if (JSON.stringify(after) !== JSON.stringify(seeded)) {
      throw new Error(`${path}: denied mutation changed the Admin-seeded document`);
    }
  }
  return res;
}

async function commit(writes, token) {
  return fetch(`${BASE}:commit`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify({
      writes: writes.map(({
        path,
        fields,
        transforms = [],
        updateMask,
        currentDocument,
        delete: deletePath,
        transform,
      }) => {
        if (deletePath || path == null) {
          return {
            delete: `${DOCUMENT_NAME_BASE}/${deletePath || path}`,
            ...(currentDocument ? { currentDocument } : {}),
          };
        }
        return {
          update: {
            name: `${DOCUMENT_NAME_BASE}/${path}`,
            fields,
          },
          ...(updateMask ? { updateMask: { fieldPaths: updateMask } } : {}),
          ...(currentDocument ? { currentDocument } : {}),
          ...(transforms.length > 0 ? { updateTransforms: transforms } : {}),
          ...(transform ? { transform } : {}),
        };
      }),
    }),
  });
}

async function expectAllowed(label, promise) {
  const res = await promise;
  if (!res.ok) throw new Error(`${label}: expected allowed, got ${res.status} ${await res.text()}`);
  passed += 1;
  console.log(`✓ ${label}`);
  return res;
}

async function expectDenied(label, promise) {
  const res = await promise;
  if (![401, 403].includes(res.status)) {
    throw new Error(`${label}: expected denied, got ${res.status} ${await res.text()}`);
  }
  passed += 1;
  console.log(`✓ ${label}`);
  return res;
}

function familyDoc(uid, archivedParents = [], userIds = [uid], activeParentIds = [uid], overrides = {}) {
  return {
    created_by: s(uid),
    user_ids: arr(userIds.map(s)),
    active_parent_user_ids: arr(activeParentIds.map(s)),
    archived_parent_user_ids: arr(archivedParents.map(s)),
    created_at: ts(),
    updated_at: ts(),
    ...overrides,
  };
}

function memberDoc(uid, role = "parent", overrides = {}) {
  return {
    name: s(role === "parent" ? "부모" : "아이"),
    role: s(role),
    gender: s("unknown"),
    user_id: role === "parent" ? s(uid) : n(),
    archived_at: n(),
    deleted_at: n(),
    created_at: ts(),
    updated_at: ts(),
    ...overrides,
  };
}

function userDoc(familyId, memberId, overrides = {}) {
  return {
    uid: overrides.uid || s("fixture-user"),
    email: overrides.email || s("fixture@example.com"),
    signUpDate: overrides.signUpDate || ts(),
    lastLoginDate: overrides.lastLoginDate || ts(),
    locale: overrides.locale || s("en_US"),
    onboarded: overrides.onboarded || b(false),
    created_at: overrides.created_at || ts(),
    family_id: familyId == null ? n() : s(familyId),
    member_id: memberId == null ? n() : s(memberId),
    updated_at: ts(),
    ...overrides,
  };
}

function bootstrapParentDoc(uid) {
  return {
    name: s("부모"),
    gender: s("unknown"),
    birth_date: n(),
    role: s("parent"),
    user_id: s(uid),
    created_at: ts(),
    updated_at: ts(),
  };
}

function bootstrapChildDoc() {
  return {
    name: s("아이"),
    gender: s("unknown"),
    birth_date: ts("2020-01-01T12:00:00.000Z"),
    birth_civil_date: s("2020-01-01"),
    is_born: b(true),
    role: s("child"),
    user_id: n(),
    created_at: ts(),
    updated_at: ts(),
  };
}

function validTodo(overrides = {}) {
  return {
    title: s("규칙 테스트"),
    guide_id: n(),
    source_guide_id: n(),
    source_guide_item_id: n(),
    subscription_id: n(),
    guide_version: n(),
    subject_kind: s("family"),
    subject_member_id: n(),
    anchor_ref: n(),
    anchor_offset: n(),
    schedule_rule: n(),
    shift_intent: map({
      kind: s("pinned"),
      start: s("2026-06-01"),
      end: s("2026-06-01"),
      precision: s("day"),
    }),
    sort_order: i(1),
    window_start: s("2026-06-01"),
    window_end: s("2026-06-01"),
    precision: s("day"),
    status: s("pending"),
    memo: n(),
    completed_at: n(),
    completed_by: n(),
    archived_at: n(),
    archived_by: n(),
    deleted_at: n(),
    pending_purge_at: n(),
    previous_status: n(),
    task_type: n(),
    created_at: ts(),
    updated_at: ts(),
    updated_by: s("parent-1"),
    ...overrides,
  };
}


function validGuideTodo(overrides = {}) {
  return validTodo({
    guide_id: s("us_ca_grade8_events"),
    source_guide_id: s("us_ca_grade8_events"),
    source_guide_item_id: s("us_ca_g8_01"),
    subscription_id: s("sub-1"),
    guide_version: i(1),
    subject_kind: s("member"),
    subject_member_id: s("child-1"),
    anchor_ref: map({ owner_member_id: s("child-1"), kind: s("school_entry_date") }),
    schedule_rule: map({
      calendar: s("gregorian"),
      distance: map({ year: i(0), month: i(2) }),
      target: map({ day: i(1) }),
      windowDuration: map({ day: i(7) }),
    }),
    shift_intent: map({ kind: s("none") }),
    sort_order: i(1),
    task_type: s("annual_calendar_event"),
    ...overrides,
  });
}

function guideSubscription(overrides = {}) {
  return {
    guide_id: s("us_ca_grade8_events"),
    guide_document_id: s("us_ca_grade8_events"),
    subject_kind: s("member"),
    subject_member_id: s("child-1"),
    anchor_ref: map({ owner_member_id: s("child-1"), kind: s("school_entry_date") }),
    guide_version: i(1),
    subscribed_at: ts(),
    unsubscribed_at: n(),
    pending_upgrade_to: n(),
    approved_at: n(),
    created_at: ts(),
    updated_at: ts(),
    ...overrides,
  };
}

function activity(overrides = {}) {
  return {
    created_by: s("parent-1"),
    action: s(".todoCreated"),
    target_todo_ids: arr([s("todo-ok")]),
    before_snapshot: arr([]),
    after_snapshot: arr([]),
    created_at: ts(),
    ...overrides,
  };
}
function guideOperationTodoCreate(overrides = {}) {
  const guideId = "operation-guide";
  const subscriptionId = `${guideId}__child-1`;
  return {
    id: s(`${subscriptionId}__operation-item`),
    title: s("Guide operation Todo"),
    guide_id: s(guideId),
    source_guide_id: s(guideId),
    source_guide_item_id: s("operation-item"),
    subscription_id: s(subscriptionId),
    guide_version: i(1),
    subject_kind: s("member"),
    subject_member_id: s("child-1"),
    anchor_ref: map({ owner_member_id: s("child-1"), kind: s("school_entry_date") }),
    anchor_offset: n(),
    schedule_rule: map({
      calendar: s("gregorian"),
      distance: map({ month: i(2) }),
      target: map({ day: i(1) }),
      windowDuration: map({ day: i(7) }),
    }),
    shift_intent: map({ kind: s("none") }),
    sort_order: i(1),
    window_start: s("2026-06-01"),
    window_end: s("2026-06-07"),
    precision: s("week"),
    status: s("pending"),
    memo: n(),
    completed_at: n(),
    completed_by: n(),
    archived_at: n(),
    archived_by: n(),
    deleted_at: n(),
    pending_purge_at: n(),
    previous_status: n(),
    task_type: n(),
    ...overrides,
  };
}

function operationPayload(type, actorMemberId = "parent-1") {
  const guideId = "us_ca_grade8_events";
  const subscriptionId = `${guideId}__child-1`;
  switch (type) {
  case "guideCreate":
    return map({
      guide_id: s("operation-guide"),
      guide_version: i(1),
      subject_member_id: s("child-1"),
      anchor_date: ts("2026-06-01T00:00:00.000Z"),
      subscription_id: s("operation-guide__child-1"),
      activity_id: s("operation-guide__child-1__subscribed"),
      todo_creates: arr([map(guideOperationTodoCreate())]),
    });
  case "statusTransition":
    return map({
      todo_id: s("todo-ok"),
      from: s("pending"),
      to: s("done"),
      actor_member_id: s(actorMemberId),
      expected_updated_at: ts("2026-06-01T00:00:00.000Z"),
    });
  case "scheduleShift":
    return map({
      target_todo_id: s("todo-ok"),
      affected_todo_ids: arr([s("todo-ok")]),
      offset: map({ day: i(1) }),
      actor_member_id: s(actorMemberId),
      expected_updated_at_by_todo_id: map({
        "todo-ok": ts("2026-06-01T00:00:00.000Z"),
      }),
    });
  case "customTodoCreate":
    return map({
      title: s("Operation custom Todo"),
      member_ids: arr([s("child-1")]),
      subject_kind: s("member"),
      guide_id: n(),
      window_start: s("2026-06-01"),
      window_end: s("2026-06-01"),
      precision: s("day"),
      due_at: n(),
      actor_member_id: s(actorMemberId),
    });
  case "softDeleteTodo":
  case "archiveTodo":
  case "restoreTodo":
  case "undoDeleteTodo":
  case "permanentlyDeleteTodo":
    return map({
      todo_id: s("todo-ok"),
      actor_member_id: s(actorMemberId),
      expected_updated_at: ts("2026-06-01T00:00:00.000Z"),
    });
  case "guideUnsubscribe":
    return map({
      subscription_id: s(subscriptionId),
      subject_member_id: s("child-1"),
      guide_id: s(guideId),
      guide_version: i(1),
      actor_member_id: s(actorMemberId),
    });
  case "guideUpgrade":
    return map({
      subscription_id: s(subscriptionId),
      subject_member_id: s("child-1"),
      guide_id: s(guideId),
      guide_version: i(1),
      to_version: i(2),
      actor_member_id: s(actorMemberId),
    });
  default:
    throw new Error(`No operation payload fixture for ${type}`);
  }
}

function operationDoc(type, actorUid, actorMemberId = "parent-1", overrides = {}) {
  const payload = "payload" in overrides
    ? overrides.payload
    : operationPayload(type, actorMemberId);
  return {
    schema_version: i(1),
    type: s(type),
    actor_uid: s(actorUid),
    actor_member_id: s(actorMemberId),
    payload,
    created_at: ts(),
    state: s("queued"),
    attempt_count: i(0),
    last_error_code: n(),
    updated_at: ts(),
    ...overrides,
  };
}


function markPassed() {
  passed += 1;
}

function getPassed() {
  return passed;
}

function shutdown() {
  return adminApp.delete();
}

async function expectOperationDeniedWithoutTargetWrite(root, owner, label, operationId, fields) {
  const targetPath = `${root}/todos/operation-zero-write-${operationId}`;
  const targetFixture = validTodo();
  await seedAdmin(targetPath, targetFixture);
  await expectDenied(label, commit([
    { path: `${root}/operations/${operationId}`, fields },
    {
      path: targetPath,
      fields: {
        ...targetFixture,
        memo: s("must-not-write"),
        updated_at: ts(),
      },
    },
  ], owner.idToken));
  const after = await readAdmin(targetPath);
  if (after == null || after.memo != null) {
    throw new Error(`${label}: denied operation wrote a target-domain Todo`);
  }
  markPassed();
  console.log(`✓ ${label} leaves zero target-domain writes`);
}


module.exports = {
  expectOperationDeniedWithoutTargetWrite,
  AUTH_URL,
  FIRESTORE_URL,
  PROJECT_ID,
  DATABASE_ID,
  BASE,
  DOCUMENT_NAME_BASE,
  admin,
  adminApp,
  adminDb,
  decodeValue,
  seedAdmin,
  readAdmin,
  s,
  i,
  d,
  b,
  ts,
  arr,
  map,
  n,
  minutesFromNow,
  withServerTimestamps,
  passed,
  signUp,
  firestore,
  commit,
  expectAllowed,
  expectDenied,
  familyDoc,
  memberDoc,
  userDoc,
  bootstrapParentDoc,
  bootstrapChildDoc,
  validTodo,
  validGuideTodo,
  guideSubscription,
  activity,
  guideOperationTodoCreate,
  operationPayload,
  operationDoc,
  markPassed,
  getPassed,
  shutdown,
};
