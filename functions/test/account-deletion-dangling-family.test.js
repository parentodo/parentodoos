"use strict";
// Account deletion against an in-memory Firestore: deleting a user whose family_id names a missing family erases the
// only trace an old revision's final pass leaves (the check's danglingUserLinks row), so the deletion logs it.
const test = require("node:test");
const assert = require("node:assert/strict");
const logger = require("firebase-functions/logger");
const { runDatabaseSteps } = require("../src/account-deletion-steps");
const { memDb } = require("./memory-firestore");

const NOW = new Date("2026-11-28T00:00:00Z");
const PAST = new Date("2026-10-01T00:00:00Z");
const DANGLING = "deleted_user_dangling_family";

async function deleteAccount(t, seed, uid) {
  const errors = [];
  t.mock.method(logger, "error", (message, fields) => { errors.push([message, fields]); });
  t.mock.method(logger, "warn", () => {});
  t.mock.method(logger, "info", () => {});
  const mem = memDb({ ...seed, accountDeletionRequests: { [uid]: { state: "running" } } });
  const result = await runDatabaseSteps({
    db: mem.db, uid, databaseId: "parentodo-prod", now: NOW, deadline: null, clock: () => NOW,
    recordRef: mem.db.collection("accountDeletionRequests").doc(uid), fenceRef: mem.db.collection("accountDeletions").doc(uid),
    afterStep: async () => {},
  });
  return { result, errors, docs: mem.docs };
}

test("deleting a user linked to a missing family logs deleted_user_dangling_family with the family id", async (t) => {
  const { result, errors, docs } = await deleteAccount(t, { users: { B: { uid: "B", family_id: "F", member_id: "m1" } } }, "B");
  assert.equal(result, null, "the deletion finishes");
  assert.equal(docs.has("users/B"), false, "the user document is deleted");
  assert.deepEqual(errors.filter(([message]) => message === DANGLING), [[DANGLING, { databaseId: "parentodo-prod", familyId: "F" }]]);
});

test("a last parent's own deletion purges the family and logs no dangling family", async (t) => {
  const { result, errors, docs } = await deleteAccount(t, {
    family: { F: { created_by: "U", user_ids: ["U"], active_parent_user_ids: ["U"], archived_parent_user_ids: [], created_at: PAST, deleted_at: null } },
    "family/F/members": { U: { user_id: "U", role: "parent" } },
    "family/F/todos": { t1: { title: "x" } },
    users: { U: { uid: "U", family_id: "F", member_id: "U" } },
  }, "U");
  assert.equal(result, null, "the deletion finishes");
  assert.equal(docs.has("family/F"), false, "the family is purged");
  assert.equal(docs.has("users/U"), false, "the user document is deleted");
  assert.deepEqual(errors.filter(([message]) => message === DANGLING), []);
});

test("deleting a user linked to a family that exists logs no dangling family", async (t) => {
  const { result, errors } = await deleteAccount(t, {
    family: { live: { created_by: "C", user_ids: ["C"], active_parent_user_ids: ["C"], archived_parent_user_ids: [], created_at: PAST, deleted_at: null } },
    users: { B: { uid: "B", family_id: "live", member_id: "m1" }, C: { uid: "C", family_id: "live", member_id: "C" } },
  }, "B");
  assert.equal(result, null, "the deletion finishes");
  assert.deepEqual(errors.filter(([message]) => message === DANGLING), []);
});

test("deleting a user with no family logs no dangling family", async (t) => {
  const { result, errors } = await deleteAccount(t, { users: { B: { uid: "B", family_id: null, member_id: null } } }, "B");
  assert.equal(result, null, "the deletion finishes");
  assert.deepEqual(errors.filter(([message]) => message === DANGLING), []);
});
