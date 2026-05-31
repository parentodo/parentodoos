#!/usr/bin/env node
// Seed policy-aligned test data into Firebase Emulators.
// Requires Node.js 18+ (native fetch) and running Auth + Firestore emulators.
// Usage: node scripts/seed-emulator-data.js

const AUTH_URL = process.env.FIREBASE_AUTH_EMULATOR_HOST
  ? `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`
  : "http://127.0.0.1:9099";
const FIRESTORE_URL = process.env.FIRESTORE_EMULATOR_HOST
  ? `http://${process.env.FIRESTORE_EMULATOR_HOST}`
  : "http://127.0.0.1:8080";
const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
// Emulators use (default); named DBs are deploy-time targets only.
const DATABASE_ID = process.env.FIRESTORE_DATABASE_ID || "(default)";

function timestamp(date = new Date()) {
  return { timestampValue: date.toISOString() };
}

function string(value) {
  return value == null ? { nullValue: null } : { stringValue: value };
}

function integer(value) {
  return { integerValue: String(value) };
}

function boolean(value) {
  return { booleanValue: value };
}

function array(values) {
  return { arrayValue: { values } };
}

function map(fields) {
  return { mapValue: { fields } };
}

async function request(url, options = {}) {
  const res = await fetch(url, options);
  if (!res.ok) {
    const body = await res.text();
    throw new Error(`${options.method || "GET"} ${url} failed (${res.status}): ${body}`);
  }
  return res.json();
}

async function writeDoc(path, fields, idToken) {
  return request(`${FIRESTORE_URL}/v1/projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents/${path}`, {
    method: "PATCH",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${idToken}`,
    },
    body: JSON.stringify({ fields }),
  });
}

async function main() {
  const email = `test-${Date.now()}@parentodo.dev`;
  const password = "test1234";
  const signUp = await request(
    `${AUTH_URL}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    }
  );

  const uid = signUp.localId;
  const idToken = signUp.idToken;
  const familyId = `seed-family-${Date.now()}`;
  const parentMemberId = "parent-1";
  const childMemberId = "child-1";
  const subscriptionId = "sub-birth-basic-child-1";
  const now = new Date();

  await writeDoc(`users/${uid}`, {
    uid: string(uid),
    email: string(email),
    onboarded: boolean(true),
    locale: string("ko_KR"),
    family_id: string(familyId),
    member_id: string(parentMemberId),
    created_at: timestamp(now),
    updated_at: timestamp(now),
  }, idToken);

  await writeDoc(`family/${familyId}`, {
    created_by: string(uid),
    user_ids: array([string(uid)]),
    active_parent_user_ids: array([string(uid)]),
    created_at: timestamp(now),
    updated_at: timestamp(now),
  }, idToken);

  await writeDoc(`family/${familyId}/members/${parentMemberId}`, {
    name: string("엄마"),
    gender: string("female"),
    role: string("parent"),
    user_id: string(uid),
    birth_date: { nullValue: null },
    archived_at: { nullValue: null },
    deleted_at: { nullValue: null },
    created_at: timestamp(now),
    updated_at: timestamp(now),
  }, idToken);

  await writeDoc(`family/${familyId}/members/${childMemberId}`, {
    name: string("아이"),
    gender: string("unknown"),
    role: string("child"),
    user_id: { nullValue: null },
    birth_date: timestamp(new Date("2026-01-15T00:00:00.000Z")),
    archived_at: { nullValue: null },
    deleted_at: { nullValue: null },
    created_at: timestamp(now),
    updated_at: timestamp(now),
  }, idToken);

  await writeDoc(`family/${familyId}/guideSubscriptions/${subscriptionId}`, {
    guide_id: string("birth-basic"),
    guide_document_id: string("guide-birth-basic"),
    subject_kind: string("member"),
    subject_member_id: string(childMemberId),
    anchor_ref: map({ member_id: string(childMemberId), kind: string("birth_date") }),
    guide_version: integer(1),
    started_at: timestamp(now),
    unsubscribed_at: { nullValue: null },
    pending_upgrade_to: { nullValue: null },
    approved_at: { nullValue: null },
    created_at: timestamp(now),
    updated_at: timestamp(now),
  }, idToken);

  await writeDoc(`family/${familyId}/todos/todo-1`, {
    title: string("예방접종 확인"),
    guide_id: string("guide-birth-basic"),
    source_guide_id: string("birth-basic"),
    source_guide_item_id: string("vaccination-check"),
    subscription_id: string(subscriptionId),
    guide_version: integer(1),
    subject_kind: string("member"),
    subject_member_id: string(childMemberId),
    anchor_ref: map({ member_id: string(childMemberId), kind: string("birth_date") }),
    anchor_offset: { nullValue: null },
    schedule_rule: { nullValue: null },
    shift_intent: map({
      kind: string("pinned"),
      window_start: timestamp(new Date("2026-06-01T00:00:00.000Z")),
      window_end: timestamp(new Date("2026-06-01T00:00:00.000Z")),
      precision: string("day"),
    }),
    sort_order: integer(1),
    window_start: string("2026-06-01"),
    window_end: string("2026-06-01"),
    precision: string("day"),
    due_at: timestamp(new Date("2026-06-01T00:00:00.000Z")),
    status: string("pending"),
    memo: { nullValue: null },
    completed_at: { nullValue: null },
    archived_at: { nullValue: null },
    archived_by: { nullValue: null },
    deleted_at: { nullValue: null },
    pending_purge_at: { nullValue: null },
    task_type: { nullValue: null },
    created_at: timestamp(now),
    updated_at: timestamp(now),
  }, idToken);

  console.log("Created policy-aligned emulator seed data");
  console.log(`  User: ${uid} (${email} / ${password})`);
  console.log(`  Family: ${familyId}`);
  console.log(`  Subscription: ${subscriptionId}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
