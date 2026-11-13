#!/usr/bin/env node
// Seed policy-aligned test data into Firebase Emulators.
// Requires Node.js 18+ (native fetch) and running Auth + Firestore emulators.
// Usage: node scripts/dev/seed-emulator-data.js
//
// Writes go through the emulator's Firestore rules with the seeded user's token,
// so a drift between this script and the app contract fails here instead of
// creating documents the app cannot read.

const fs = require("node:fs");
const path = require("node:path");

const AUTH_URL = process.env.FIREBASE_AUTH_EMULATOR_HOST
  ? `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`
  : "http://127.0.0.1:9099";
const FIRESTORE_URL = process.env.FIRESTORE_EMULATOR_HOST
  ? `http://${process.env.FIRESTORE_EMULATOR_HOST}`
  : "http://127.0.0.1:8080";
const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
// Emulators use (default); named DBs are deploy-time targets only.
const DATABASE_ID = process.env.FIRESTORE_DATABASE_ID || "(default)";
const DOCUMENTS = `projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents`;

// The seeded Todo mirrors this bundled Guide's first item, so item id, title,
// schedule rule and task type cannot drift from the app's data.
const GUIDE_ID = "us_ca_baby_first_year";
const GUIDE_PATH = path.join(
  __dirname,
  "../..",
  "parentodo-ios",
  "Parentodo",
  "Resources",
  "guides",
  `${GUIDE_ID}.json`
);

function timestamp(date) {
  return { timestampValue: date.toISOString() };
}

function toValue(value) {
  if (value == null) return { nullValue: null };
  if (value instanceof Date) return timestamp(value);
  if (typeof value === "string") return { stringValue: value };
  if (typeof value === "number") {
    return Number.isInteger(value) ? { integerValue: String(value) } : { doubleValue: value };
  }
  if (typeof value === "boolean") return { booleanValue: value };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(toValue) } };
  return { mapValue: { fields: fieldsOf(value) } };
}

function fieldsOf(object) {
  return Object.fromEntries(Object.entries(object).map(([key, value]) => [key, toValue(value)]));
}

function civilDay(date) {
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${date.getFullYear()}-${month}-${day}`;
}

// Guide JSON uses snake_case (the app loads it with .convertFromSnakeCase), but
// ScheduleRule's own Codable writes camelCase into Firestore.
function camelize(value) {
  if (Array.isArray(value)) return value.map(camelize);
  if (value && typeof value === "object") {
    return Object.fromEntries(
      Object.entries(value).map(([key, nested]) => [
        key.replace(/_([a-z])/g, (_, letter) => letter.toUpperCase()),
        camelize(nested),
      ])
    );
  }
  return value;
}

async function request(url, options, idToken) {
  const headers = { "Content-Type": "application/json" };
  if (idToken) headers.Authorization = `Bearer ${idToken}`;
  const res = await fetch(url, { ...options, headers });
  if (!res.ok) {
    const body = await res.text();
    throw new Error(`${options.method || "GET"} ${url} failed (${res.status}): ${body}`);
  }
  return res.json();
}

function documentWrite(docPath, fields) {
  return { update: { name: `${DOCUMENTS}/${docPath}`, fields: fieldsOf(fields) } };
}

async function writeDoc(docPath, fields, idToken) {
  return request(`${FIRESTORE_URL}/v1/${DOCUMENTS}/${docPath}`, {
    method: "PATCH",
    body: JSON.stringify({ fields: fieldsOf(fields) }),
  }, idToken);
}

async function commit(writes, idToken) {
  return request(`${FIRESTORE_URL}/v1/${DOCUMENTS}:commit`, {
    method: "POST",
    body: JSON.stringify({ writes }),
  }, idToken);
}

async function main() {
  const email = `test-${Date.now()}@parentodo.dev`;
  const password = "test1234";
  const signUp = await request(
    `${AUTH_URL}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key`,
    {
      method: "POST",
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    }
  );

  const uid = signUp.localId;
  const idToken = signUp.idToken;
  const familyId = `seed-family-${Date.now()}`;
  const childMemberId = "child-1";
  const now = new Date();
  const guide = JSON.parse(fs.readFileSync(GUIDE_PATH, "utf8"));
  const item = guide.items[0];
  const subscriptionId = `${GUIDE_ID}__${childMemberId}`;
  const todoId = `${subscriptionId}__${item.id}`;

  const user = {
    uid,
    email,
    signUpDate: now,
    lastLoginDate: now,
    locale: "en_US",
    onboarded: true,
    family_id: null,
    member_id: null,
    created_at: now,
    updated_at: now,
  };

  // Rules bootstrap the family, the parent Member and the User's family link in
  // one atomic write: each branch validates the other two against their
  // post-write state, so sequential writes are rejected.
  await writeDoc(`users/${uid}`, user, idToken);
  await commit([
    documentWrite(`family/${familyId}`, {
      created_by: uid,
      user_ids: [uid],
      active_parent_user_ids: [uid],
      archived_parent_user_ids: [],
      created_at: now,
      updated_at: now,
    }),
    documentWrite(`family/${familyId}/members/${uid}`, {
      name: "Parent",
      gender: "female",
      role: "parent",
      user_id: uid,
      birth_date: null,
      created_at: now,
      updated_at: now,
    }),
    documentWrite(`users/${uid}`, { ...user, family_id: familyId, member_id: uid, updated_at: now }),
  ], idToken);

  await writeDoc(`family/${familyId}/members/${childMemberId}`, {
    name: "Alex",
    gender: "male",
    role: "child",
    user_id: null,
    birth_date: now,
    is_born: true,
    created_at: now,
    updated_at: now,
  }, idToken);

  // The Todo create validates the subscription created in the same commit.
  await commit([
    documentWrite(`family/${familyId}/guideSubscriptions/${subscriptionId}`, {
      guide_id: GUIDE_ID,
      guide_document_id: GUIDE_ID,
      subject_kind: "member",
      subject_member_id: childMemberId,
      anchor_ref: { owner_member_id: childMemberId, kind: guide.anchor_type },
      guide_version: 1,
      subscribed_at: now,
      unsubscribed_at: null,
      pending_upgrade_to: null,
      approved_at: null,
      created_at: now,
      updated_at: now,
    }),
    documentWrite(`family/${familyId}/todos/${todoId}`, {
      title: item.title,
      guide_id: GUIDE_ID,
      source_guide_id: GUIDE_ID,
      source_guide_item_id: item.id,
      subscription_id: subscriptionId,
      guide_version: 1,
      subject_kind: "member",
      subject_member_id: childMemberId,
      anchor_ref: { owner_member_id: childMemberId, kind: guide.anchor_type },
      anchor_offset: null,
      schedule_rule: camelize(item.schedule_rule),
      shift_intent: { kind: "none" },
      sort_order: item.sort_order,
      // The Guide's window duration is seven days from birth; the child is born
      // today, so the Todo lands in the current week instead of the far future.
      window_start: civilDay(now),
      window_end: civilDay(new Date(now.getTime() + 7 * 24 * 60 * 60 * 1000)),
      precision: "week",
      status: "pending",
      memo: null,
      completed_at: null,
      completed_by: null,
      occurred_on: null,
      archived_at: null,
      archived_by: null,
      deleted_at: null,
      pending_purge_at: null,
      previous_status: null,
      task_type: item.task_type,
      created_at: now,
      updated_at: now,
      updated_by: uid,
    }),
  ], idToken);

  console.log("Created policy-aligned emulator seed data");
  console.log(`  User: ${uid} (${email} / ${password})`);
  console.log(`  Family: ${familyId}`);
  console.log(`  Subscription: ${subscriptionId}`);
  console.log(`  Todo: ${todoId}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
