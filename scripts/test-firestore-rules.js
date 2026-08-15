#!/usr/bin/env node
// Firestore Security Rules regression tests using only emulator REST APIs.
// Run: firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 "node scripts/test-firestore-rules.js"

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
const admin = require("../functions/node_modules/firebase-admin");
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
    birth_date: ts("2020-01-01T00:00:00.000Z"),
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
      window_start: ts("2026-06-01T00:00:00.000Z"),
      window_end: ts("2026-06-01T00:00:00.000Z"),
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

async function main() {
  for (const childCount of [0, 2, 13, 18]) {
    const bootstrap = await signUp(`bootstrap-${childCount}`);
    const familyId = `bootstrap-${childCount}-${Date.now()}`;
    const root = `family/${familyId}`;
    const parentId = bootstrap.localId;
    const initialUser = userDoc(null, null, { uid: s(bootstrap.localId) });
    await seedAdmin(`users/${bootstrap.localId}`, initialUser);
    const writes = [
      { path: root, fields: familyDoc(bootstrap.localId) },
      { path: `${root}/members/${parentId}`, fields: bootstrapParentDoc(bootstrap.localId) },
    ];
    for (let index = 0; index < childCount; index += 1) {
      writes.push({ path: `${root}/members/child-${index}`, fields: bootstrapChildDoc() });
    }
    writes.push({
      path: `users/${bootstrap.localId}`,
      fields: { ...initialUser, family_id: s(familyId), member_id: s(parentId), updated_at: ts() },
    });
    await expectAllowed(`bootstrap with N=${childCount} children is allowed`, commit(writes, bootstrap.idToken));
    if (!await readAdmin(root) || !await readAdmin(`${root}/members/${parentId}`)
      || !await readAdmin(`users/${bootstrap.localId}`)) {
      throw new Error(`bootstrap N=${childCount}: committed graph was not readable`);
    }
    for (let index = 0; index < childCount; index += 1) {
      if (!await readAdmin(`${root}/members/child-${index}`)) {
        throw new Error(`bootstrap N=${childCount}: child ${index} was not readable`);
      }
    }
    passed += 1;
    console.log(`✓ bootstrap N=${childCount} readback is complete`);
  }
  {
    const bootstrap = await signUp("bootstrap-incomplete");
    const familyId = `bootstrap-incomplete-${Date.now()}`;
    const root = `family/${familyId}`;
    await seedAdmin(`users/${bootstrap.localId}`, userDoc(null, null, { uid: s(bootstrap.localId) }));
    await expectDenied(
      "bootstrap rejects a Family without reciprocal User and canonical Parent writes",
      firestore("PATCH", root, bootstrap.idToken, familyDoc(bootstrap.localId))
    );
    if (await readAdmin(root)) throw new Error("incomplete bootstrap left a family document");
  }
  {
    const bootstrap = await signUp("bootstrap-negative");
    const familyId = `bootstrap-negative-${Date.now()}`;
    const root = `family/${familyId}`;
    const initialUser = userDoc(null, null, { uid: s(bootstrap.localId) });
    await seedAdmin(`users/${bootstrap.localId}`, initialUser);
    await expectDenied("bootstrap rejects legacy random parent member id", commit([
      { path: root, fields: familyDoc(bootstrap.localId) },
      { path: `${root}/members/legacy-parent`, fields: bootstrapParentDoc(bootstrap.localId) },
      {
        path: `users/${bootstrap.localId}`,
        fields: { ...initialUser, family_id: s(familyId), member_id: s("legacy-parent"), updated_at: ts() },
      },
    ], bootstrap.idToken));
    if (await readAdmin(root)) throw new Error("legacy random parent denial left a family document");
  }
  const owner = await signUp("owner");
  const outsider = await signUp("outsider");
  const familyUser = await signUp("family-user");
  const familyId = `rules-${Date.now()}`;
  const root = `family/${familyId}`;

  await seedAdmin(root, familyDoc(
    owner.localId,
    [],
    [owner.localId, familyUser.localId],
    [owner.localId]
  ));
  const ownerUser = userDoc(familyId, "parent-1", { uid: s(owner.localId) });
  await seedAdmin(`users/${owner.localId}`, ownerUser);
  await expectDenied("client Family membership additions require an authoritative flow", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId, outsider.localId], [owner.localId])
  ));
  await expectDenied("client Family membership updates cannot schedule deletion", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId], {
      deleted_at: ts(),
      scheduled_hard_delete_at: ts(minutesFromNow(30 * 24 * 60)),
      deletion_requested_by: s(owner.localId),
    })
  ));
  await expectAllowed("owner can create parent member", firestore("PATCH", `${root}/members/parent-1`, owner.idToken, memberDoc(owner.localId)));
  await expectAllowed("owner can create child member", firestore("PATCH", `${root}/members/child-1`, owner.idToken, memberDoc(null, "child")));
  await expectAllowed("owner can create extended member label", firestore("PATCH", `${root}/members/extended-1`, owner.idToken, memberDoc(null, "extended")));
  await expectAllowed("owner user link identifies authenticated parent member", firestore(
    "PATCH",
    `users/${owner.localId}`,
    owner.idToken,
    { ...ownerUser, updated_at: ts() }
  ));
  await expectDenied("family document with unsupported field is rejected", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId], { household_name: s("Legacy") })
  ));
  await expectDenied("member document with unsupported field is rejected", firestore(
    "PATCH",
    `${root}/members/member-unsupported-field`,
    owner.idToken,
    memberDoc(null, "child", { legacy_avatar_url: s("https://example.invalid/avatar.png") })
  ));
  await expectDenied("non-active family user cannot add outsider user id", firestore(
    "PATCH",
    root,
    familyUser.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId, outsider.localId], [owner.localId])
  ));
  await expectDenied("non-active family user cannot rebind family creator", firestore(
    "PATCH",
    root,
    familyUser.idToken,
    familyDoc(outsider.localId, [], [owner.localId, familyUser.localId], [owner.localId])
  ));
  await expectDenied("non-active family user cannot promote parent list", firestore(
    "PATCH",
    root,
    familyUser.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId, familyUser.localId])
  ));
  await expectDenied("non-active family user cannot rebind member role", firestore(
    "PATCH",
    `${root}/members/child-1`,
    familyUser.idToken,
    memberDoc(null, "parent")
  ));
  await expectDenied("non-active family user cannot rebind member user id", firestore(
    "PATCH",
    `${root}/members/child-1`,
    familyUser.idToken,
    memberDoc(familyUser.localId, "child")
  ));
  await expectDenied("active parent cannot mutate a Member role outside an authoritative flow", firestore(
    "PATCH",
    `${root}/members/child-1`,
    owner.idToken,
    memberDoc(null, "parent")
  ));
  await expectDenied("active parent cannot rebind a Member user id outside an authoritative flow", firestore(
    "PATCH",
    `${root}/members/child-1`,
    owner.idToken,
    memberDoc(owner.localId, "child")
  ));
  await expectDenied("non-member cannot write family todo", firestore("PATCH", `${root}/todos/nonmember`, outsider.idToken, validTodo()));

  await expectDenied("client Todo create is denied; Admin fixture remains unchanged", firestore("PATCH", `${root}/todos/todo-ok`, owner.idToken, validTodo()));
  await seedAdmin(`${root}/todos/todo-ok`, validTodo());
  const metadataTodo = validTodo();
  await seedAdmin(`${root}/todos/metadata-only`, metadataTodo);
  await expectAllowed("document-local memo metadata update remains allowed", firestore(
    "PATCH",
    `${root}/todos/metadata-only`,
    owner.idToken,
    { ...metadataTodo, memo: s("metadata-only"), updated_at: ts() }
  ));
  await expectDenied("client guide subscription write is denied", firestore("PATCH", `${root}/guideSubscriptions/birth-basic__child-1`, owner.idToken, guideSubscription()));
  const guideSubscriptionId = "us_ca_grade8_events__child-1";
  const guideTodoId = `${guideSubscriptionId}__us_ca_g8_01`;
  const atomicGuideSubscription = guideSubscription();
  const atomicGuideTodo = validGuideTodo({
    subscription_id: s(guideSubscriptionId),
    updated_by: s("parent-1"),
  });
  await expectAllowed("Guide Activity retains the legacy created_by-only dotted-action form", commit([
    {
      path: `${root}/guideSubscriptions/${guideSubscriptionId}`,
      fields: atomicGuideSubscription,
    },
    {
      path: `${root}/todos/${guideTodoId}`,
      fields: atomicGuideTodo,
    },
    {
      path: `${root}/activities/${guideSubscriptionId}__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s(guideTodoId)]),
      }),
    },
  ], owner.idToken));
  function guideActivityCommit(subscriptionId, itemId, activityFields) {
    const todoId = `${subscriptionId}__${itemId}`;
    return commit([
      {
        path: `${root}/guideSubscriptions/${subscriptionId}`,
        fields: guideSubscription({
          guide_id: s(subscriptionId.split("__")[0]),
          guide_document_id: s(subscriptionId.split("__")[0]),
        }),
      },
      {
        path: `${root}/todos/${todoId}`,
        fields: validGuideTodo({
          guide_id: s(subscriptionId.split("__")[0]),
          source_guide_id: s(subscriptionId.split("__")[0]),
          source_guide_item_id: s(itemId),
          subscription_id: s(subscriptionId),
        }),
      },
      {
        path: `${root}/activities/${subscriptionId}__subscribed`,
        fields: activity({
          action: s("subscriptionSubscribed"),
          target_todo_ids: arr([s(todoId)]),
          ...activityFields,
        }),
      },
    ], owner.idToken);
  }
  await expectAllowed(
    "Guide Activity accepts canonical actor fields, action alias, and dual snapshot identity",
    guideActivityCommit("canonical-activity__child-1", "canonical-item", {
      actor_member_id: s("parent-1"),
      actor_name: s("부모"),
      after_snapshot: arr([map({ id: s("canonical-activity__child-1__canonical-item"), todo_id: s("canonical-activity__child-1__canonical-item") })]),
    })
  );
  await expectDenied(
    "Guide Activity rejects spoofed actor name",
    guideActivityCommit("spoofed-actor-name__child-1", "spoofed-name-item", {
      actor_member_id: s("parent-1"),
      actor_name: s("다른 이름"),
    })
  );
  await expectDenied(
    "Guide Activity rejects spoofed actor member",
    guideActivityCommit("spoofed-actor-member__child-1", "spoofed-member-item", {
      actor_member_id: s("child-1"),
      actor_name: s("아이"),
    })
  );
  await expectDenied(
    "Guide Activity rejects mismatched snapshot id and todo_id",
    guideActivityCommit("mismatched-snapshot__child-1", "mismatched-item", {
      after_snapshot: arr([map({ id: s("first-todo"), todo_id: s("second-todo") })]),
    })
  );
  await expectDenied("Guide Todo with unsupported precision is rejected", commit([
    {
      path: `${root}/guideSubscriptions/invalid-precision-guide__child-1`,
      fields: guideSubscription({
        guide_id: s("invalid-precision-guide"),
        guide_document_id: s("invalid-precision-guide"),
      }),
    },
    {
      path: `${root}/todos/invalid-precision-guide__child-1__us_ca_g8_01`,
      fields: validGuideTodo({
        guide_id: s("invalid-precision-guide"),
        source_guide_id: s("invalid-precision-guide"),
        subscription_id: s("invalid-precision-guide__child-1"),
        precision: s("quarter"),
      }),
    },
    {
      path: `${root}/activities/invalid-precision-guide__child-1__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s("invalid-precision-guide__child-1__us_ca_g8_01")]),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide Todo with unsupported task type is rejected", commit([
    {
      path: `${root}/guideSubscriptions/invalid-task-type-guide__child-1`,
      fields: guideSubscription({
        guide_id: s("invalid-task-type-guide"),
        guide_document_id: s("invalid-task-type-guide"),
      }),
    },
    {
      path: `${root}/todos/invalid-task-type-guide__child-1__us_ca_g8_01`,
      fields: validGuideTodo({
        guide_id: s("invalid-task-type-guide"),
        source_guide_id: s("invalid-task-type-guide"),
        subscription_id: s("invalid-task-type-guide__child-1"),
        task_type: s("unsupported_task_type"),
      }),
    },
    {
      path: `${root}/activities/invalid-task-type-guide__child-1__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s("invalid-task-type-guide__child-1__us_ca_g8_01")]),
      }),
    },
  ], owner.idToken));
  const transformedSubscriptionId = "timestamp-guide__child-1";
  const transformedTodoId = `${transformedSubscriptionId}__timestamp-item`;
  const transformedSubscription = withServerTimestamps(guideSubscription({
    guide_id: s("timestamp-guide"),
    guide_document_id: s("timestamp-guide"),
  }), ["subscribed_at", "created_at", "updated_at"]);
  const transformedTodo = withServerTimestamps(validGuideTodo({
    guide_id: s("timestamp-guide"),
    source_guide_id: s("timestamp-guide"),
    source_guide_item_id: s("timestamp-item"),
    subscription_id: s(transformedSubscriptionId),
  }), ["updated_at"]);
  const transformedActivity = withServerTimestamps(activity({
    target_todo_ids: arr([s(transformedTodoId)]),
    action: s(".subscriptionSubscribed"),
  }), ["created_at"]);
  await expectAllowed("atomic Guide creation accepts server timestamp transforms", commit([
    { path: `${root}/guideSubscriptions/${transformedSubscriptionId}`, ...transformedSubscription },
    { path: `${root}/todos/${transformedTodoId}`, ...transformedTodo },
    { path: `${root}/activities/${transformedSubscriptionId}__subscribed`, ...transformedActivity },
  ], owner.idToken));
  await expectDenied("replayed Guide creation cannot mutate an existing atomic projection", commit([
    { path: `${root}/guideSubscriptions/${guideSubscriptionId}`, fields: atomicGuideSubscription },
    { path: `${root}/todos/${guideTodoId}`, fields: atomicGuideTodo },
    {
      path: `${root}/activities/${guideSubscriptionId}__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s(guideTodoId)]),
      }),
    },
  ], owner.idToken));
  await expectDenied("standalone valid Guide subscription is denied", commit([
    {
      path: `${root}/guideSubscriptions/standalone__child-1`,
      fields: guideSubscription({
        guide_id: s("standalone"),
        guide_document_id: s("standalone"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide subscription Activity with arbitrary ID is denied", commit([
    {
      path: `${root}/activities/arbitrary-activity-id`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s(guideTodoId)]),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide Todo with wrong deterministic ID is denied", commit([
    {
      path: `${root}/todos/wrong-guide-todo-id`,
      fields: atomicGuideTodo,
    },
  ], owner.idToken));
  await expectDenied("Guide Todo with child actor is denied", commit([
    {
      path: `${root}/todos/${guideSubscriptionId}__wrong-actor`,
      fields: validGuideTodo({
        subscription_id: s(guideSubscriptionId),
        source_guide_item_id: s("wrong-actor"),
        updated_by: s("child-1"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide Todo without matching subscription is denied", commit([
    {
      path: `${root}/todos/missing-subscription__us_ca_g8_01`,
      fields: validGuideTodo({
        subscription_id: s("missing-subscription"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide subscription with mismatched guide document ID is rejected", firestore(
    "PATCH",
    `${root}/guideSubscriptions/mismatched-guide-document`,
    owner.idToken,
    guideSubscription({ guide_document_id: s("other-guide") })
  ));
  await expectDenied("guide subscription with unsupported field is rejected", firestore(
    "PATCH",
    `${root}/guideSubscriptions/birth-basic__child-1-unsupported`,
    owner.idToken,
    guideSubscription({ legacy_guide_item_id: s("legacy-rule") })
  ));
  await expectDenied("client guide todo create with schedule rule is denied", firestore("PATCH", `${root}/todos/guide-ok`, owner.idToken, validGuideTodo()));
  await expectDenied("client guide todo with week-of-month target is denied", firestore(
    "PATCH",
    `${root}/todos/guide-week-of-month`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_10"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(8), month: i(8) }),
        target: map({ weekOfMonth: i(2) }),
        windowDuration: map({ day: i(7) }),
      }),
    })
  ));
  await expectDenied("client schedule rule with minimum interval is denied", firestore(
    "PATCH",
    `${root}/todos/guide-min-interval`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_11"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(1), weekOfYear: i(2), day: i(3) }),
        target: map({ month: i(5), day: i(15) }),
        windowDuration: s("mid"),
        minIntervalFromPrevious: map({ day: i(14) }),
      }),
    })
  ));
  await expectDenied("min-interval guide todo cannot be shifted earlier through direct rules path", firestore(
    "PATCH",
    `${root}/todos/guide-min-interval`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_11"),
      window_start: s("2026-05-15"),
      window_end: s("2026-05-22"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(1), weekOfYear: i(2), day: i(3) }),
        target: map({ month: i(5), day: i(15) }),
        windowDuration: s("mid"),
        minIntervalFromPrevious: map({ day: i(14) }),
      }),
    })
  ));
  await expectDenied("client schedule rule with snake_case aliases is denied", firestore(
    "PATCH",
    `${root}/todos/guide-snake-case-schedule`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_12"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(2), week_of_year: i(1), day: i(4) }),
        target: map({ week_of_month: i(3), day: i(2) }),
        window_duration: map({ day: i(5) }),
        min_interval_from_previous: map({ month: i(1) }),
      }),
    })
  ));
  await expectDenied("guide todo with schedule rule but no anchor ref is rejected", firestore(
    "PATCH",
    `${root}/todos/guide-no-anchor`,
    owner.idToken,
    validGuideTodo({ anchor_ref: n() })
  ));
  await expectDenied("anchor offset todo without anchor ref is rejected", firestore(
    "PATCH",
    `${root}/todos/offset-no-anchor`,
    owner.idToken,
    validTodo({
      anchor_offset: map({ day: i(3) }),
      shift_intent: map({ kind: s("none") }),
    })
  ));
  await expectDenied("guide subscription without anchor ref is rejected", firestore(
    "PATCH",
    `${root}/guideSubscriptions/birth-basic__child-1-no-anchor`,
    owner.idToken,
    guideSubscription({ anchor_ref: n() })
  ));
  await expectDenied("client activity append is denied", firestore("PATCH", `${root}/activities/act-1`, owner.idToken, activity()));
  await expectDenied("client activity append remains denied", firestore(
    "PATCH",
    `${root}/activities/act-2`,
    owner.idToken,
    activity({ action: s(".todoDone"), target_todo_ids: arr([s("todo-ok"), s("todo-done")]) })
  ));
  await seedAdmin(`${root}/activities/act-1`, activity());
  await seedAdmin(
    `${root}/activities/act-2`,
    activity({ action: s(".todoDone"), target_todo_ids: arr([s("todo-ok"), s("todo-done")]) })
  );
  await expectDenied("activity with unsupported top-level field is rejected", firestore(
    "PATCH",
    `${root}/activities/act-unsupported-field`,
    owner.idToken,
    activity({ occurred_at: ts() })
  ));
  await expectDenied("activity update of existing first entry is rejected", firestore(
    "PATCH",
    `${root}/activities/act-1`,
    owner.idToken,
    activity({ action: s(".todoShifted") })
  ));
  await expectDenied("activity update of existing second entry is rejected", firestore(
    "PATCH",
    `${root}/activities/act-2`,
    owner.idToken,
    activity({ action: s(".todoUndone") })
  ));
  await expectDenied("activity delete of existing first entry is rejected", firestore("DELETE", `${root}/activities/act-1`, owner.idToken));
  await expectDenied("activity delete of existing second entry is rejected", firestore("DELETE", `${root}/activities/act-2`, owner.idToken));
  await expectDenied("activity without actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-no-actor`,
    owner.idToken,
    activity({ created_by: n() })
  ));
  await expectDenied("activity missing actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-missing-actor`,
    owner.idToken,
    activity({ created_by: undefined })
  ));
  await expectDenied("activity with empty actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-empty-actor`,
    owner.idToken,
    activity({ created_by: s("") })
  ));
  await expectDenied("activity with non-string actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-non-string-actor`,
    owner.idToken,
    activity({ created_by: i(1) })
  ));
  await expectDenied("activity with non-timestamp created_at is rejected", firestore(
    "PATCH",
    `${root}/activities/act-created-at-type`,
    owner.idToken,
    activity({ created_at: s("2026-06-01") })
  ));
  await expectDenied("legacy activity shape is rejected", firestore("PATCH", `${root}/activities/act-legacy`, owner.idToken, {
    todo_id: s("todo-ok"),
    kind: s("created"),
    occurred_at: ts(),
  }));
  // REQ-004/005/015: durable operation ABI, state machine, and family isolation.
  async function expectOperationDeniedWithoutTargetWrite(label, operationId, fields) {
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
    passed += 1;
    console.log(`✓ ${label} leaves zero target-domain writes`);
  }

  const operationTypes = [
    "guideCreate",
    "statusTransition",
    "scheduleShift",
    "customTodoCreate",
    "softDeleteTodo",
    "archiveTodo",
    "restoreTodo",
    "undoDeleteTodo",
    "permanentlyDeleteTodo",
    "guideUnsubscribe",
    "guideUpgrade",
  ];
  for (const [index, type] of operationTypes.entries()) {
    await expectAllowed(
      `REQ-004 REQ-005 active parent creates queued ${type} operation`,
      firestore(
        "PATCH",
        `${root}/operations/valid-${index}`,
        owner.idToken,
        operationDoc(type, owner.localId)
      )
    );
  }
  const statusTransitionPayload = (occurredOn, overrides = {}) => map({
    ...operationPayload("statusTransition", "parent-1").mapValue.fields,
    ...(occurredOn === undefined ? {} : { occurred_on: occurredOn }),
    ...overrides,
  });
  for (const [name, occurredOn, overrides] of [
    ["missing", undefined, {}],
    ["null", n(), {}],
    ["canonical date", s("2026-06-01"), { from: s("done"), to: s("pending") }],
  ]) {
    await expectAllowed(
      `REQ-005 status transition accepts ${name} occurred_on`,
      firestore(
        "PATCH",
        `${root}/operations/status-occurred-on-${name.replaceAll(" ", "-")}`,
        owner.idToken,
        operationDoc("statusTransition", owner.localId, "parent-1", {
          payload: statusTransitionPayload(occurredOn, overrides),
        })
      )
    );
  }
  for (const [name, occurredOn] of [
    ["non-string", i(1)],
    ["timestamp", ts()],
    ["non-canonical format", s("2026-6-01")],
    ["invalid month", s("2026-13-01")],
  ]) {
    await expectDenied(
      `REQ-005 status transition rejects ${name} occurred_on`,
      firestore(
        "PATCH",
        `${root}/operations/status-invalid-occurred-on-${name.replaceAll(" ", "-")}`,
        owner.idToken,
        operationDoc("statusTransition", owner.localId, "parent-1", {
          payload: statusTransitionPayload(occurredOn),
        })
      )
    );
  }
  await expectAllowed(
    "REQ-004 REQ-005 same-family member reads an operation",
    firestore("GET", `${root}/operations/valid-0`, familyUser.idToken)
  );
  await expectDenied(
    "REQ-015 non-member cannot read a family operation",
    firestore("GET", `${root}/operations/valid-0`, outsider.idToken)
  );

  const operationDrainer = await signUp("operation-drainer");
  await seedAdmin(root, familyDoc(
    owner.localId,
    [],
    [owner.localId, familyUser.localId, operationDrainer.localId],
    [owner.localId, operationDrainer.localId]
  ));
  await expectAllowed("REQ-005 active parent can create second drainer Member", firestore(
    "PATCH",
    `${root}/members/operation-drainer`,
    owner.idToken,
    memberDoc(operationDrainer.localId)
  ));
  const drainableOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 actor creates queued operation",
    firestore(
      "PATCH",
      `${root}/operations/drainable`,
      owner.idToken,
      drainableOperation
    )
  );
  await expectDenied(
    "REQ-005 peer active parent cannot acknowledge another actor's queued operation",
    commit([{
      path: `${root}/operations/drainable`,
      fields: {
        state: s("acknowledged"),
        last_error_code: n(),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], operationDrainer.idToken)
  );
  await expectAllowed(
    "REQ-005 operation actor may acknowledge its queued operation",
    commit([{
      path: `${root}/operations/drainable`,
      fields: {
        state: s("acknowledged"),
        last_error_code: n(),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 acknowledged operation is immutable",
    commit([{
      path: `${root}/operations/drainable`,
      fields: { last_error_code: s("schema") },
      updateMask: ["last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 terminal operation client deletion is denied",
    firestore("DELETE", `${root}/operations/drainable`, owner.idToken)
  );

  const retryOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 creates queued operation for retry state matrix",
    firestore("PATCH", `${root}/operations/retry`, owner.idToken, retryOperation)
  );
  await expectAllowed(
    "REQ-005 queued retry increments attempt and uses server request time",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(1),
        last_error_code: s("network"),
      },
      updateMask: ["attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued retry rejects attempt jumps",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(3),
        last_error_code: s("server"),
      },
      updateMask: ["attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued retry rejects non-retry error codes",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(2),
        last_error_code: s("schema"),
      },
      updateMask: ["attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued retry requires request-time updated_at",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(2),
        last_error_code: s("server"),
        updated_at: ts("2020-01-01T00:00:00.000Z"),
      },
      updateMask: ["attempt_count", "last_error_code", "updated_at"],
    }], owner.idToken)
  );

  const rejectedOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 creates queued operation for rejection state matrix",
    firestore("PATCH", `${root}/operations/rejected`, owner.idToken, rejectedOperation)
  );
  await expectAllowed(
    "REQ-005 queued operation transitions once to rejected",
    commit([{
      path: `${root}/operations/rejected`,
      fields: {
        state: s("rejected"),
        last_error_code: s("schema"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 rejected operation cannot return to queued",
    commit([{
      path: `${root}/operations/rejected`,
      fields: {
        state: s("queued"),
        last_error_code: n(),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 acknowledged operation cannot transition to rejected",
    commit([{
      path: `${root}/operations/drainable`,
      fields: {
        state: s("rejected"),
        last_error_code: s("schema"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued operation rejects unknown state transitions",
    commit([{
      path: `${root}/operations/retry`,
      fields: { state: s("inFlight") },
      updateMask: ["state"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued acknowledgement rejects an error code",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        state: s("acknowledged"),
        last_error_code: s("server"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued rejection rejects a retry-only error code",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        state: s("rejected"),
        last_error_code: s("network"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );

  const schemaVersions = [
    ["boolean", b(true)],
    ["string", s("1")],
    ["float", d(1)],
    ["null", n()],
    ["missing", undefined],
    ["zero", i(0)],
    ["above-one", i(2)],
  ];
  for (const [name, schemaVersion] of schemaVersions) {
    await expectOperationDeniedWithoutTargetWrite(
      `REQ-005 REQ-015 rejects ${name} schema_version with zero target writes`,
      `schema-${name}`,
      operationDoc("statusTransition", owner.localId, "parent-1", {
        schema_version: schemaVersion,
      })
    );
  }

  for (const field of [
    "type",
    "actor_uid",
    "actor_member_id",
    "payload",
    "created_at",
    "state",
    "attempt_count",
    "last_error_code",
    "updated_at",
  ]) {
    await expectOperationDeniedWithoutTargetWrite(
      `REQ-005 REQ-015 rejects missing required ${field}`,
      `missing-${field}`,
      operationDoc("statusTransition", owner.localId, "parent-1", { [field]: undefined })
    );
  }
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects unknown closed operation type",
    "unknown-type",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      type: s("unknownOperation"),
      payload: map({}),
    })
  );
  for (const [name, fields] of [
    ["non-string actor_uid", { actor_uid: i(1) }],
    ["non-string actor_member_id", { actor_member_id: i(1) }],
    ["non-map payload", { payload: s("not-a-map") }],
    ["non-timestamp created_at", { created_at: s("2026-06-01") }],
    ["non-queued creation state", { state: s("acknowledged") }],
    ["non-integer attempt_count", { attempt_count: b(false) }],
    ["non-string last_error_code", { last_error_code: i(1) }],
    ["non-timestamp updated_at", { updated_at: s("2026-06-01") }],
  ]) {
    await expectOperationDeniedWithoutTargetWrite(
      `REQ-005 REQ-015 rejects ${name}`,
      `typed-${name.replaceAll(" ", "-")}`,
      operationDoc("statusTransition", owner.localId, "parent-1", fields)
    );
  }

  for (const [index, type] of operationTypes.entries()) {
    await expectOperationDeniedWithoutTargetWrite(
      `REQ-005 REQ-015 rejects empty ${type} payload`,
      `empty-payload-${index}`,
      operationDoc(type, owner.localId, "parent-1", { payload: map({}) })
    );
  }
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects guideCreate snapshot without deterministic fields",
    "guide-snapshot",
    operationDoc("guideCreate", owner.localId, "parent-1", {
      payload: map({
        guide_id: s("operation-guide"),
        guide_version: i(1),
        subject_member_id: s("child-1"),
        anchor_date: ts(),
        subscription_id: s("operation-guide__child-1"),
        activity_id: s("operation-guide__child-1__subscribed"),
        todo_creates: arr([map(guideOperationTodoCreate({ id: s("wrong-id") }))]),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects status payload with closed-state self transition",
    "status-self-transition",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("todo-ok"),
        from: s("pending"),
        to: s("pending"),
        actor_member_id: s("parent-1"),
        expected_updated_at: ts(),
      }),
    })
  );
  await expectAllowed(
    "REQ-005 status transition accepts canonical occurred_on",
    firestore(
      "PATCH",
      `${root}/operations/status-occurred-on`,
      owner.idToken,
      operationDoc("statusTransition", owner.localId, "parent-1", {
        payload: map({
          todo_id: s("todo-ok"),
          from: s("pending"),
          to: s("done"),
          actor_member_id: s("parent-1"),
          expected_updated_at: ts(),
          occurred_on: s("2026-06-01"),
        }),
      })
    )
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects non-canonical occurred_on",
    "status-invalid-occurred-on",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("todo-ok"),
        from: s("pending"),
        to: s("done"),
        actor_member_id: s("parent-1"),
        expected_updated_at: ts(),
        occurred_on: s("06/01/2026"),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects schedule payload with duplicate affected Todo IDs",
    "schedule-duplicates",
    operationDoc("scheduleShift", owner.localId, "parent-1", {
      payload: map({
        target_todo_id: s("todo-ok"),
        affected_todo_ids: arr([s("todo-ok"), s("todo-ok")]),
        offset: map({ day: i(1) }),
        actor_member_id: s("parent-1"),
        expected_updated_at_by_todo_id: map({ "todo-ok": ts() }),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects custom Todo member outside the family",
    "custom-foreign-member",
    operationDoc("customTodoCreate", owner.localId, "parent-1", {
      payload: map({
        title: s("Operation custom Todo"),
        member_ids: arr([s("foreign-member")]),
        subject_kind: s("member"),
        guide_id: n(),
        window_start: s("2026-06-01"),
        window_end: s("2026-06-01"),
        precision: s("day"),
        due_at: n(),
        actor_member_id: s("parent-1"),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects lifecycle payload without expected timestamp",
    "lifecycle-revision",
    operationDoc("archiveTodo", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("todo-ok"),
        actor_member_id: s("parent-1"),
        expected_updated_at: s("not-a-timestamp"),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-005 REQ-015 rejects guide upgrade without increasing target version",
    "guide-upgrade-version",
    operationDoc("guideUpgrade", owner.localId, "parent-1", {
      payload: map({
        subscription_id: s("us_ca_grade8_events__child-1"),
        subject_member_id: s("child-1"),
        guide_id: s("us_ca_grade8_events"),
        guide_version: i(1),
        to_version: i(1),
        actor_member_id: s("parent-1"),
      }),
    })
  );

  await expectOperationDeniedWithoutTargetWrite(
    "REQ-015 rejects non-member operation actor",
    "outsider-actor",
    operationDoc("statusTransition", outsider.localId, "parent-1")
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-015 rejects actor_member_id from another family",
    "foreign-actor-member",
    operationDoc("statusTransition", owner.localId, "foreign-parent", {
      payload: operationPayload("statusTransition", "foreign-parent"),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-015 rejects payload actor_member_id mismatch",
    "payload-actor-mismatch",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: operationPayload("statusTransition", "child-1"),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-015 rejects forged actor_uid from an otherwise active parent",
    "forged-actor-uid",
    operationDoc("statusTransition", outsider.localId)
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-015 rejects queued creation by a non-active family user",
    "inactive-family-user",
    operationDoc("statusTransition", familyUser.localId)
  );

  const foreignOperationFamily = `foreign-operation-${Date.now()}`;
  await seedAdmin(
    `family/${foreignOperationFamily}/todos/foreign-todo`,
    validTodo()
  );
  await expectOperationDeniedWithoutTargetWrite(
    "REQ-015 rejects cross-family Todo target with zero target-domain writes",
    "cross-family-target",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("foreign-todo"),
        from: s("pending"),
        to: s("done"),
        actor_member_id: s("parent-1"),
        expected_updated_at: ts(),
      }),
    })
  );

  const immutableOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 creates queued operation for immutable identity checks",
    firestore("PATCH", `${root}/operations/immutable`, owner.idToken, immutableOperation)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable actor mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { actor_uid: s(outsider.localId) },
      updateMask: ["actor_uid"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable payload mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: {
        payload: map({
          todo_id: s("todo-ok"),
          from: s("pending"),
          to: s("skipped"),
          actor_member_id: s("parent-1"),
          expected_updated_at: ts(),
        }),
      },
      updateMask: ["payload"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable created_at mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { created_at: ts("2020-01-01T00:00:00.000Z") },
      updateMask: ["created_at"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable schema_version mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { schema_version: i(2) },
      updateMask: ["schema_version"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable type mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { type: s("archiveTodo") },
      updateMask: ["type"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable actor_member_id mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { actor_member_id: s("child-1") },
      updateMask: ["actor_member_id"],
    }], owner.idToken)
  );

  const invitePath = `${root}/invites/operation-rules-invite`;
  const inviteFixture = {
    token: s("operation-rules-token"),
    short_code: s("123456"),
    family_id: s(familyId),
    created_by: s(owner.localId),
    expires_at: ts(minutesFromNow(60)),
    used: b(false),
    used_by: n(),
    created_at: ts(),
    updated_at: ts(),
  };
  await expectDenied(
    "REQ-015 client Invite create is denied",
    firestore("PATCH", invitePath, owner.idToken, inviteFixture)
  );
  await seedAdmin(invitePath, inviteFixture);
  await expectDenied(
    "REQ-015 client Invite reads are denied",
    firestore("GET", invitePath, outsider.idToken)
  );
  await expectDenied(
    "REQ-015 client Invite update is denied while callable/Admin accept remains available",
    firestore("PATCH", invitePath, owner.idToken, {
      ...inviteFixture,
      used: b(true),
      used_by: s(owner.localId),
      updated_at: ts(),
    })
  );

  await expectDenied("invalid status is rejected", firestore("PATCH", `${root}/todos/bad-status`, owner.idToken, validTodo({ status: s("open") })));
  await expectDenied("todo without updated_by is rejected", firestore("PATCH", `${root}/todos/bad-updated-by`, owner.idToken, validTodo({ updated_by: undefined })));
  await expectDenied("todo with empty updated_by is rejected", firestore("PATCH", `${root}/todos/bad-empty-updated-by`, owner.idToken, validTodo({ updated_by: s("") })));
  await expectDenied("todo with non-timestamp updated_at is rejected", firestore("PATCH", `${root}/todos/bad-updated-at-type`, owner.idToken, validTodo({ updated_at: s("2026-06-01") })));
  await expectDenied("todo update without updated_by is rejected", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ updated_by: undefined })
  ));
  await expectDenied("todo update with non-timestamp updated_at is rejected", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ updated_at: s("2026-06-01") })
  ));
  await expectDenied("done todo without completed_by is rejected", firestore("PATCH", `${root}/todos/bad-done-actor`, owner.idToken, validTodo({ status: s("done"), completed_at: ts() })));
  await expectDenied("done todo update without completed_by is rejected", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ status: s("done"), completed_at: ts() })
  ));
  await expectDenied("done todo with empty completed_by is rejected", firestore("PATCH", `${root}/todos/bad-empty-completed-by`, owner.idToken, validTodo({ status: s("done"), completed_at: ts(), completed_by: s("") })));
  await expectDenied("done todo with non-timestamp completed_at is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-completed-at-type`,
    owner.idToken,
    validTodo({ status: s("done"), completed_at: s("2026-06-01"), completed_by: s("parent-1") })
  ));
  await expectDenied("todo with only completed_by is rejected", firestore("PATCH", `${root}/todos/bad-completion-pair`, owner.idToken, validTodo({ completed_by: s("parent-1") })));
  await expectDenied("pending todo with completion timestamp and actor is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-completion-pair`,
    owner.idToken,
    validTodo({ completed_at: ts(), completed_by: s("parent-1") })
  ));
  await seedAdmin(`${root}/todos/todo-done`, validTodo());
  await expectDenied("client status update is denied", firestore(
    "PATCH",
    `${root}/todos/todo-done`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await expectDenied("member subject without member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-1`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: n() })));
  await expectDenied("family subject with member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-2`, owner.idToken, validTodo({ subject_kind: s("family"), subject_member_id: s("child-1") })));
  await expectDenied("member subject with empty member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-empty-member`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: s("") })));
  await expectDenied("member subject with non-string member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-non-string-member`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: i(1) })));
  await expectDenied("undetermined subject with member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-undetermined-member`, owner.idToken, validTodo({ subject_kind: s("undetermined"), subject_member_id: s("child-1") })));
  await expectDenied("unknown subject kind is rejected", firestore("PATCH", `${root}/todos/bad-subject-kind`, owner.idToken, validTodo({ subject_kind: s("household"), subject_member_id: n() })));
  await expectDenied("null subject kind is rejected", firestore("PATCH", `${root}/todos/bad-subject-null-kind`, owner.idToken, validTodo({ subject_kind: n(), subject_member_id: n() })));
  await expectDenied("client todo write with undetermined subject is denied", firestore("PATCH", `${root}/todos/todo-undetermined-subject`, owner.idToken, validTodo({ subject_kind: s("undetermined"), subject_member_id: n() })));
  await expectDenied("todo with unsupported top-level field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-unsupported-field`,
    owner.idToken,
    validTodo({ legacy_visibility: arr([s("parent-1")]) })
  ));
  await expectDenied("floating todo without pinned shift intent is rejected", firestore("PATCH", `${root}/todos/bad-source`, owner.idToken, validTodo({ shift_intent: map({ kind: s("none") }) })));
  await expectDenied("forbidden DateComponents field is rejected", firestore("PATCH", `${root}/todos/bad-date-components`, owner.idToken, validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ hour: i(1) }) }) })));
  await expectDenied("DateComponents value with non-integer field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-date-components-value`,
    owner.idToken,
    validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ day: s("1") }) }) })
  ));
  await expectDenied("schedule rule with unsupported distance field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-distance-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ hour: i(1) }) }) })
  ));
  await expectDenied("schedule rule with non-map distance is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-distance-type`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: s("one-month") }) })
  ));
  await expectDenied("schedule rule with unsupported target field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-target-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), target: map({ minute: i(30) }) }) })
  ));
  await expectDenied("schedule rule with unsupported window duration field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-window-duration-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), windowDuration: map({ second: i(30) }) }) })
  ));
  await expectDenied("schedule rule with unsupported window duration label is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-window-duration-label`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), windowDuration: s("soon") }) })
  ));
  await expectDenied("schedule rule with unsupported min interval field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-min-interval-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), minIntervalFromPrevious: map({ nanosecond: i(1) }) }) })
  ));
  await expectDenied("schedule rule with non-integer snake_case min interval is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-snake-min-interval-value`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), min_interval_from_previous: map({ day: s("14") }) }) })
  ));
  await expectDenied("schedule rule with unknown field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-unknown-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), weekday: i(1) }) })
  ));
  await expectDenied("schedule rule with non-map value is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-type`,
    owner.idToken,
    validGuideTodo({ schedule_rule: s("monthly") })
  ));
  await expectDenied("schedule rule with unsupported calendar is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-calendar`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("iso8601"), distance: map({ month: i(1) }) }) })
  ));
  await expectDenied("archived status without purge deadline is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-missing-purge`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: n(), previous_status: s("pending") })
  ));
  await expectDenied("archived status with archive actor is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-actor`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), archived_by: s("parent-1"), previous_status: s("pending") })
  ));
  await expectDenied("archived status with archive timestamp is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-time`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), archived_at: ts(), previous_status: s("pending") })
  ));
  await expectDenied("archived status with deleted timestamp is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-deleted-at`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), deleted_at: ts(), previous_status: s("pending") })
  ));
  await expectDenied("archived status without previous_status is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-missing-previous`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), previous_status: n() })
  ));
  await expectDenied("pending todo with archive timestamp and actor is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-archive-fields`,
    owner.idToken,
    validTodo({ archived_at: ts(), archived_by: s("parent-1") })
  ));
  await expectDenied("deleted status is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-delete`,
    owner.idToken,
    validTodo({ status: s("deleted"), deleted_at: ts(), pending_purge_at: ts(minutesFromNow(5)), previous_status: s("pending") })
  ));
  await expectDenied("pending todo with deleted lifecycle fields is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-delete-fields`,
    owner.idToken,
    validTodo({ deleted_at: ts(), pending_purge_at: ts(minutesFromNow(5)) })
  ));
  await expectDenied("pending todo with previous_status is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-previous-status`,
    owner.idToken,
    validTodo({ previous_status: s("pending") })
  ));

  for (const field of ["assigned_member_id", "user_delta_days", "guide_item_id", "due_at"]) {
    const legacy = validTodo({ [field]: field === "user_delta_days" ? i(1) : field === "due_at" ? ts() : s("legacy") });
    await expectDenied(`legacy todo field ${field} is rejected`, firestore("PATCH", `${root}/todos/legacy-${field}`, owner.idToken, legacy));
  }

  await expectDenied("client archived todo write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-archived`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), previous_status: s("pending") })
  ));
  await seedAdmin(
    `${root}/todos/todo-archived`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending")
    })
  );
  await expectDenied("archived todo cannot jump directly to done", firestore(
    "PATCH",
    `${root}/todos/todo-archived`,
    owner.idToken,
    validTodo({ status: s("done"), completed_at: ts(), completed_by: s("parent-1") })
  ));

  await expectDenied("client lifecycle fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive`,
    owner.idToken,
    validTodo()
  ));
  await seedAdmin(`${root}/todos/lifecycle-archive`, validTodo());
  await expectDenied("client archive lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending")
    })
  );
  await expectDenied("client restore lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive`,
    owner.idToken,
    validTodo()
  ));
  const archivedLifecyclePurgeTime = ts(minutesFromNow(30 * 24 * 60));
  await expectDenied("client lifecycle transition fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: archivedLifecyclePurgeTime,
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive-reject`,
    validTodo({
      status: s("archived"),
      pending_purge_at: archivedLifecyclePurgeTime,
      previous_status: s("pending")
    })
  );
  await expectDenied("archived todo cannot transition directly to done", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await expectDenied("archived todo cannot mutate purge deadline while remaining archived", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(31 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("archived todo cannot mutate previous_status while remaining archived", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: archivedLifecyclePurgeTime,
      previous_status: s("done"),
    })
  ));
  await expectDenied("client done lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-done`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive-done`,
    validTodo({ status: s("done"), completed_at: ts(), completed_by: s("parent-1") })
  );
  await expectDenied("client done archive lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-done`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      completed_at: n(),
      completed_by: n(),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("done"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive-done`,
    validTodo({
      status: s("archived"),
      completed_at: n(),
      completed_by: n(),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("done")
    })
  );
  await expectDenied("client restore lifecycle completion update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-done`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
      pending_purge_at: n(),
      previous_status: n(),
    })
  ));
  await expectDenied("archive rejects mismatched previous_status", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("done"),
    })
  ));
  await expectDenied("archive rejects missing pending_purge_at", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: n(),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("restore rejects uncleared pending_purge_at", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({ pending_purge_at: ts(minutesFromNow(5)) })
  ));
  await expectDenied("client future purge fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-purge-future`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(5)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-purge-future`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(5)),
      previous_status: s("pending")
    })
  );
  await expectDenied("permanent purge rejects before pending_purge_at", firestore(
    "DELETE",
    `${root}/todos/lifecycle-purge-future`,
    owner.idToken
  ));
  await expectDenied("client past purge fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-purge-past`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-purge-past`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending")
    })
  );
  await expectDenied("client permanent purge is denied", firestore(
    "DELETE",
    `${root}/todos/lifecycle-purge-past`,
    owner.idToken
  ));
  await expectDenied("client archived-parent purge fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-purge-archived-parent`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-purge-archived-parent`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending")
    })
  );

  await expectDenied("family user outside active-parent list cannot archive member", firestore("PATCH", `${root}/members/child-1`, familyUser.idToken, {
    ...memberDoc(null, "child"),
    archived_at: ts(),
    archived_by: s(familyUser.localId),
    deletion_reason: s("memberArchived"),
  }));
  await expectDenied("client Family membership update cannot archive a parent", firestore("PATCH", root, owner.idToken, familyDoc(owner.localId, [owner.localId])));
  await expectDenied("active parent cannot perform destructive member lifecycle write outside an authoritative flow", firestore("PATCH", `${root}/members/child-1`, owner.idToken, {
    ...memberDoc(null, "child"),
    archived_at: ts(),
    archived_by: s(owner.localId),
    deletion_reason: s("memberArchived"),
  }));
  await expectDenied("client cannot create todo", firestore(
    "PATCH",
    `${root}/todos/archived-parent-create`,
    owner.idToken,
    validTodo()
  ));
  await expectDenied("client cannot complete todo", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await expectDenied("client cannot archive todo", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("client cannot archive another todo", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("client cannot permanently purge todo", firestore(
    "DELETE",
    `${root}/todos/lifecycle-purge-archived-parent`,
    owner.idToken
  ));
  await expectDenied("client cannot create todo lifecycle activity", firestore(
    "PATCH",
    `${root}/activities/act-archived-parent`,
    owner.idToken,
    activity({ action: s(".todoDone") })
  ));

  const departing = await signUp("departing-parent");
  const remaining = await signUp("remaining-parent");
  const departureFamilyId = `depart-${Date.now()}`;
  const departureRoot = `family/${departureFamilyId}`;
  const departureFamilyCreatedAt = ts("2026-06-01T00:00:00.000Z");
  const departingMemberCreatedAt = ts("2026-06-01T00:01:00.000Z");
  const remainingMemberCreatedAt = ts("2026-06-01T00:02:00.000Z");
  const departingUser = userDoc(departureFamilyId, "departing-parent-member", { uid: s(departing.localId) });
  await seedAdmin(`users/${departing.localId}`, departingUser);
  const remainingUser = userDoc(departureFamilyId, "remaining-parent-member", { uid: s(remaining.localId) });
  await seedAdmin(`users/${remaining.localId}`, remainingUser);
  await seedAdmin(
    departureRoot,
    familyDoc(
      departing.localId,
      [],
      [departing.localId, remaining.localId],
      [departing.localId, remaining.localId],
      { created_at: departureFamilyCreatedAt }
    )
  );
  await seedAdmin(
    `${departureRoot}/members/departing-parent-member`,
    memberDoc(departing.localId, "parent", { created_at: departingMemberCreatedAt })
  );
  await seedAdmin(
    `${departureRoot}/members/remaining-parent-member`,
    memberDoc(remaining.localId, "parent", { created_at: remainingMemberCreatedAt })
  );
  await expectAllowed("atomic self parent departure is allowed", commit([
    {
      path: departureRoot,
      fields: familyDoc(
        departing.localId,
        [departing.localId],
        [remaining.localId],
        [remaining.localId],
        { created_at: departureFamilyCreatedAt }
      ),
    },
    {
      path: `${departureRoot}/members/departing-parent-member`,
      fields: memberDoc(departing.localId, "parent", {
        archived_at: ts(),
        archived_by: s(departing.localId),
        deletion_reason: s("selfLeft"),
        deleted_at: n(),
        scheduled_hard_delete_at: n(),
        created_at: departingMemberCreatedAt,
      }),
    },
    {
      path: `users/${departing.localId}`,
      fields: { ...departingUser, family_id: n(), member_id: n(), updated_at: ts() },
    },
  ], departing.idToken));
  await expectDenied("archived departed parent cannot write family after leaving", firestore(
    "PATCH",
    departureRoot,
    departing.idToken,
    familyDoc(
      departing.localId,
      [departing.localId],
      [remaining.localId, departing.localId],
      [remaining.localId]
    )
  ));

  const partial = await signUp("partial-departure");
  const partialFamilyId = `partial-${Date.now()}`;
  const partialRoot = `family/${partialFamilyId}`;
  const partialFamilyCreatedAt = ts("2026-06-01T00:03:00.000Z");
  const partialMemberCreatedAt = ts("2026-06-01T00:04:00.000Z");
  const partialUser = userDoc(partialFamilyId, "partial-parent-member", { uid: s(partial.localId) });
  await seedAdmin(`users/${partial.localId}`, partialUser);
  await seedAdmin(
    partialRoot,
    familyDoc(partial.localId, [], [partial.localId], [partial.localId], {
      created_at: partialFamilyCreatedAt,
    })
  );
  await seedAdmin(
    `${partialRoot}/members/partial-parent-member`,
    memberDoc(partial.localId, "parent", { created_at: partialMemberCreatedAt })
  );
  await expectDenied("partial self departure without user link clear is denied", commit([
    {
      path: partialRoot,
      fields: familyDoc(
        partial.localId,
        [partial.localId],
        [],
        [],
        {
          deleted_at: ts(),
          scheduled_hard_delete_at: ts(minutesFromNow(30 * 24 * 60)),
          deletion_requested_by: s(partial.localId),
          created_at: partialFamilyCreatedAt,
        }
      ),
    },
    {
      path: `${partialRoot}/members/partial-parent-member`,
      fields: memberDoc(partial.localId, "parent", {
        archived_at: ts(),
        archived_by: s(partial.localId),
        deletion_reason: s("selfLeft"),
        deleted_at: n(),
        scheduled_hard_delete_at: n(),
        created_at: partialMemberCreatedAt,
      }),
    },
  ], partial.idToken));
  // Lane E1b: every direct lifecycle/shift mutation is denied; callable Functions own these writes.
  await expectDenied("E1b direct pinned write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      window_start: s("2026-06-02"),
      window_end: s("2026-06-02"),
      shift_intent: map({
        kind: s("pinned"),
        window_start: ts("2026-06-02T00:00:00.000Z"),
        window_end: ts("2026-06-02T00:00:00.000Z"),
        precision: s("day"),
      }),
    })
  ));
  await expectDenied("E1b direct window write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ window_start: s("2026-06-02"), window_end: s("2026-06-02") })
  ));
  await expectDenied("E1b direct schedule write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ schedule_rule: map({ calendar: s("gregorian"), target: map({ day: i(2) }) }) })
  ));
  await expectDenied("E1b direct shift write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ day: i(1) }) }) })
  ));
  await expectDenied("E1b direct chain write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ anchor_offset: map({ day: i(1) }) })
  ));

  console.log(`Firestore rules tests passed: ${passed}`);
}

main()
  .catch((error) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(() => adminApp.delete());
