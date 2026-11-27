"use strict";
// A signed-in client's family bootstrap batch (FamilyCreation.swift) committed through the emulator's
// Rules-enforced REST API with the user's ID token, never the admin SDK, so the Rules decide.
const { uniqueId } = require("./account-deletion-fixtures");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const AT = new Date("2026-01-05T09:00:00Z");

const s = (value) => (value == null ? { nullValue: null } : { stringValue: value });
const ts = (value = AT) => ({ timestampValue: new Date(value).toISOString() });
const arr = (values) => ({ arrayValue: { values } });

// An Auth user with users/{uid} unlinked (family_id and member_id null), as after a leave or a purge.
async function unlinkedClient(auth, db, label) {
  const email = `${uniqueId(label)}@parentodo.test`;
  const user = await auth.createUser({ email, password: "test1234" });
  const now = AT;
  await db.collection("users").doc(user.uid).set({
    uid: user.uid, email, signUpDate: now, lastLoginDate: now, locale: "en_US", onboarded: false,
    created_at: now, updated_at: now, family_id: null, member_id: null,
  });
  const response = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ email, password: "test1234", returnSecureToken: true }),
  });
  if (!response.ok) throw new Error(`sign-in failed: ${response.status} ${await response.text()}`);
  return { uid: user.uid, idToken: (await response.json()).idToken };
}

// Commits the bootstrap batch for familyId in the (default) database. Returns { status, body }.
async function commitBootstrap(db, client, familyId) {
  const user = (await db.collection("users").doc(client.uid).get()).data();
  const base = `projects/${PROJECT_ID}/databases/(default)/documents`;
  const now = ts();
  const member = { gender: s("unknown"), created_at: now, updated_at: now };
  const writes = [
    [`family/${familyId}`, {
      created_by: s(client.uid), user_ids: arr([s(client.uid)]), active_parent_user_ids: arr([s(client.uid)]),
      archived_parent_user_ids: arr([]), created_at: now, updated_at: now,
    }],
    [`family/${familyId}/members/${client.uid}`, { ...member, name: s("Parent"), birth_date: s(null), role: s("parent"), user_id: s(client.uid) }],
    [`family/${familyId}/members/child-0`, {
      ...member, name: s("Child"), birth_date: ts("2020-01-01T12:00:00.000Z"), birth_civil_date: s("2020-01-01"),
      is_born: { booleanValue: true }, role: s("child"), user_id: s(null),
    }],
    [`users/${client.uid}`, {
      uid: s(user.uid), email: s(user.email), signUpDate: ts(user.signUpDate.toDate()), lastLoginDate: ts(user.lastLoginDate.toDate()),
      locale: s(user.locale), onboarded: { booleanValue: user.onboarded }, created_at: ts(user.created_at.toDate()),
      family_id: s(familyId), member_id: s(client.uid), updated_at: now,
    }],
  ];
  const response = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/v1/${base}:commit`, {
    method: "POST",
    headers: { authorization: `Bearer ${client.idToken}`, "content-type": "application/json" },
    body: JSON.stringify({ writes: writes.map(([path, fields]) => ({ update: { name: `${base}/${path}`, fields } })) }),
  });
  return { status: response.status, body: await response.text() };
}

// The linked-family proof's predicate (proof-family-deleted/linked-family): the uids whose users doc
// names a family_id whose family document is missing.
async function linkedToMissingFamily(db, uids) {
  const dangling = [];
  for (const uid of uids) {
    const familyId = (await db.collection("users").doc(uid).get()).data()?.family_id;
    if (typeof familyId === "string" && !(await db.collection("family").doc(familyId).get()).exists) dangling.push(`${uid}->${familyId}`);
  }
  return dangling;
}

module.exports = { unlinkedClient, commitBootstrap, linkedToMissingFamily };
