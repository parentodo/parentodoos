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

const s = (value) => value == null ? { nullValue: null } : { stringValue: value };
const i = (value) => ({ integerValue: String(value) });
const b = (value) => ({ booleanValue: value });
const ts = (value = new Date()) => ({ timestampValue: new Date(value).toISOString() });
const arr = (values) => ({ arrayValue: { values } });
const map = (fields) => ({ mapValue: { fields } });
const n = () => ({ nullValue: null });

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

async function firestore(method, path, token, fields) {
  const body = fields === undefined ? undefined : JSON.stringify({ fields });
  return fetch(`${BASE}/${path}`, {
    method,
    headers: {
      ...(body ? { "Content-Type": "application/json" } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body,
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

function familyDoc(uid, archivedParents = [], userIds = [uid], activeParentIds = [uid]) {
  return {
    created_by: s(uid),
    user_ids: arr(userIds.map(s)),
    active_parent_user_ids: arr(activeParentIds.map(s)),
    archived_parent_user_ids: arr(archivedParents.map(s)),
    created_at: ts(),
    updated_at: ts(),
  };
}

function memberDoc(uid, role = "parent") {
  return {
    name: s(role === "parent" ? "부모" : "아이"),
    role: s(role),
    gender: s("unknown"),
    user_id: role === "parent" ? s(uid) : n(),
    archived_at: n(),
    deleted_at: n(),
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
    due_at: ts("2026-06-01T00:00:00.000Z"),
    status: s("pending"),
    memo: n(),
    completed_at: n(),
    archived_at: n(),
    archived_by: n(),
    deleted_at: n(),
    pending_purge_at: n(),
    task_type: n(),
    created_at: ts(),
    updated_at: ts(),
    ...overrides,
  };
}

function guideSubscription(overrides = {}) {
  return {
    guide_id: s("birth-basic"),
    guide_document_id: s("guide-doc"),
    subject_kind: s("member"),
    subject_member_id: s("child-1"),
    anchor_ref: map({ member_id: s("child-1"), kind: s("birth_date") }),
    guide_version: i(1),
    started_at: ts(),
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
    todo_id: s("todo-ok"),
    kind: s("created"),
    occurred_at: ts(),
    actor_member_id: n(),
    previous_snapshot: n(),
    next_snapshot: n(),
    ...overrides,
  };
}

async function main() {
  const owner = await signUp("owner");
  const outsider = await signUp("outsider");
  const familyUser = await signUp("family-user");
  const familyId = `rules-${Date.now()}`;
  const root = `family/${familyId}`;

  await expectAllowed("owner can create own family", firestore("PATCH", root, owner.idToken, familyDoc(owner.localId)));
  await expectAllowed("active parent can add family user outside active-parent list", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId])
  ));
  await expectAllowed("owner can create parent member", firestore("PATCH", `${root}/members/parent-1`, owner.idToken, memberDoc(owner.localId)));
  await expectAllowed("owner can create child member", firestore("PATCH", `${root}/members/child-1`, owner.idToken, memberDoc(null, "child")));
  await expectDenied("non-member cannot write family todo", firestore("PATCH", `${root}/todos/nonmember`, outsider.idToken, validTodo()));

  await expectAllowed("valid pinned family todo is accepted", firestore("PATCH", `${root}/todos/todo-ok`, owner.idToken, validTodo()));
  await expectAllowed("valid guide subscription is accepted", firestore("PATCH", `${root}/guideSubscriptions/sub-1`, owner.idToken, guideSubscription()));
  await expectAllowed("activity create is accepted", firestore("PATCH", `${root}/activities/act-1`, owner.idToken, activity()));
  await expectDenied("activity update is rejected", firestore("PATCH", `${root}/activities/act-1`, owner.idToken, activity({ kind: s("shifted") })));
  await expectDenied("activity delete is rejected", firestore("DELETE", `${root}/activities/act-1`, owner.idToken));

  await expectDenied("invalid status is rejected", firestore("PATCH", `${root}/todos/bad-status`, owner.idToken, validTodo({ status: s("open") })));
  await expectDenied("member subject without member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-1`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: n() })));
  await expectDenied("family subject with member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-2`, owner.idToken, validTodo({ subject_kind: s("family"), subject_member_id: s("child-1") })));
  await expectDenied("floating todo without pinned shift intent is rejected", firestore("PATCH", `${root}/todos/bad-source`, owner.idToken, validTodo({ shift_intent: map({ kind: s("none") }) })));
  await expectDenied("forbidden DateComponents field is rejected", firestore("PATCH", `${root}/todos/bad-date-components`, owner.idToken, validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ hour: i(1) }) }) })));
  await expectDenied("archived status without archive timestamp is rejected", firestore("PATCH", `${root}/todos/bad-archive`, owner.idToken, validTodo({ status: s("archived"), archived_at: n() })));

  for (const field of ["assigned_member_id", "user_delta_days", "guide_item_id"]) {
    const legacy = validTodo({ [field]: field === "user_delta_days" ? i(1) : s("legacy") });
    await expectDenied(`legacy todo field ${field} is rejected`, firestore("PATCH", `${root}/todos/legacy-${field}`, owner.idToken, legacy));
  }

  await expectAllowed("archived todo with timestamp is accepted", firestore("PATCH", `${root}/todos/todo-archived`, owner.idToken, validTodo({ status: s("archived"), archived_at: ts(), archived_by: s(owner.localId) })));
  await expectDenied("archived todo cannot jump directly to done", firestore("PATCH", `${root}/todos/todo-archived`, owner.idToken, validTodo({ status: s("done"), completed_at: ts() })));

  await expectDenied("family user outside active-parent list cannot archive member", firestore("PATCH", `${root}/members/child-1`, familyUser.idToken, {
    ...memberDoc(null, "child"),
    archived_at: ts(),
    archived_by: s(familyUser.localId),
    deletion_reason: s("memberArchived"),
  }));
  await expectAllowed("owner can mark self archived in family policy", firestore("PATCH", root, owner.idToken, familyDoc(owner.localId, [owner.localId])));
  await expectDenied("inactive archived parent cannot perform destructive member lifecycle write", firestore("PATCH", `${root}/members/child-1`, owner.idToken, {
    ...memberDoc(null, "child"),
    archived_at: ts(),
    archived_by: s(owner.localId),
    deletion_reason: s("memberArchived"),
  }));

  console.log(`Firestore rules tests passed: ${passed}`);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
